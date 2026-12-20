/// 3.3.5a's rewards by the world data: the reputation of Northrend's dungeons and the tabards that turn it to another
/// faction, Dungeon Finder gear locks, and a jewelcrafter's perfect gems.
module dmangos.world.tests.wrathrewards;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;
import std.algorithm.searching : canFind;
import dmangos.bytes : ByteReader;
import dmangos.protocol.dungeonfinder : ClientLfgJoin, ClientLfgSetRoles, JoinResult, LockReason;
import dmangos.protocol.group : ClientGroupName;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.character.player : PlayerState;
import dmangos.world.character.inventory : Item, ItemPosCount, itemPos;
import dmangos.world.character.quests : QuestState, QuestStatus;
import dmangos.world.core.defines;
import dmangos.world.data.worlddata : ItemTemplate;
import dmangos.world.social.dungeonqueue : DungeonRole;
import dmangos.world.tests.testclient : TestClient, bodyOf;

import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.updatefields : PLAYER_FIELD_HONOR_CURRENCY;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;

/// A heroic dungeon's creature earns the Alliance Vanguard's reputation, or the champion's faction's.
unittest
{
    if (!haveRealData())
        return;
    enum uint utgardeKeep = 574, heroic = 1, vanguard = 1037, argentCrusade = 1106, argentChampion = 57_819;
    auto party = new Scene(utgardeKeep, Position(153.789, -86.548, 12.551), [classPaladin], 80,
        dungeonDifficulty: heroic);
    auto hero = party.heroes[0].session.character;
    uint victim;
    foreach (entry, ref gain; party.w.context.worldData.onKillReputation)
        if (gain.faction[0] == vanguard && gain.value[0] >= 15)
            victim = entry;
    assert(victim, "no heroic creature earns it");
    int standing(uint faction)
    {
        return hero.state.reputation.standingWith(faction);
    }
    const vanguardBefore = standing(vanguard), crusadeBefore = standing(argentCrusade);
    hero.reputations.rewardKillReputation(victim, 81, 1);
    assert(standing(vanguard) > vanguardBefore);
    const earned = standing(vanguard);
    assert(standing(argentCrusade) == crusadeBefore);
    party.castTriggered(0, argentChampion, hero.state.guid);
    assert(hero.state.auras.find(argentChampion) !is null);
    hero.reputations.rewardKillReputation(victim, 81, 1);
    assert(standing(argentCrusade) > crusadeBefore && standing(vanguard) == earned);
}

/// Gem Perfection: about one cut in five is perfect; without it none is.
unittest
{
    if (!haveRealData())
        return;
    enum uint boldBloodstone = 53_831, perfection = 55_534, perfectBold = 41_432;
    auto w = RealWorld.make(20_261_219, true);
    const row = boldBloodstone in w.context.worldData.skillExtraItems;
    assert(row !is null && row.perfect == perfectBold && row.specialization == perfection && row.chance == 20);
}

/// A battleground daily (Call to Arms: Warsong Gulch) pays its twenty kills' worth of honor.
unittest
{
    if (!haveRealData())
        return;
    enum uint northrend = 571, callToArms = 11_338;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80);
    auto hero = party.heroes[0].session.character;
    const quest = party.w.context.worldData.quests.quest(callToArms);
    assert(quest !is null && quest.rewHonorableKills, "the quest pays no honor");
    const before = hero.state.values.get!PLAYER_FIELD_HONOR_CURRENCY;
    hero.quests.rewardQuest(*quest, 0);
    const gained = hero.state.values.get!PLAYER_FIELD_HONOR_CURRENCY - before;
    assert(gained == cast(uint)(quest.rewHonorableKills * 80 * 1.55f), format!"%s honor"(gained));
}

/// A Call to Arms match pays the first win, repeat win and loss rewards from the Random Battleground system.
unittest
{
    import dmangos.protocol.battleground : BattlegroundType;
    import dmangos.world.events.gameevents : GameEvent, GameEvents, ScheduleType;
    import dmangos.world.instances.battleground : Battleground, Side, Winner, bonusHonor;

    if (!haveRealData())
        return;
    immutable ushort[BattlegroundType] calls = [
        BattlegroundType.eyeOfTheStorm: 21,
        BattlegroundType.strandOfTheAncients: 2053,
        BattlegroundType.isleOfConquest: 2054,
    ];
    foreach (type, id; calls)
    {
        auto w = RealWorld.make();
        const holiday = w.context.calendar.gameEvents.events[id].holiday;
        auto calendar = new GameEvents;
        calendar.events[id] = GameEvent(id, ScheduleType.serverSide, holiday: holiday);
        w.context.calendar.gameEvents = calendar;
        auto alliance = w.character(710, "Allied", 1, 80, []);
        auto horde = w.character(711, "Hordling", 1, 80, [], 2);
        auto winner = alliance.session.character, loser = horde.session.character;
        uint instance;
        Battleground finish(bool random = false)
        {
            // Use the ordinary finish path with no objective rewards, so the scores show the queue bonus alone.
            auto copy = new Battleground(w.context, ++instance, type);
            copy.arrived(winner.state, Side.alliance);
            copy.arrived(loser.state, Side.horde);
            copy.random = random;
            copy.end(Winner.alliance);
            return copy;
        }
        void expectBonus(const Battleground copy, uint victory, uint defeat)
        {
            assert(copy.members[710].bonusHonor == bonusHonor(victory, *copy.template_, 80));
            assert(copy.members[711].bonusHonor == bonusHonor(defeat, *copy.template_, 80));
        }
        const arenaBefore = winner.honor.arenaCurrency;
        auto ordinary = finish();
        assert(!ordinary.weekend && winner.honor.arenaCurrency == arenaBefore);
        expectBonus(ordinary, 0, 0);

        calendar.start(id, true);
        ushort[] started, stopped;
        calendar.update(w.context.unixTime, started, stopped);
        auto featured = finish();
        assert(featured.weekend && winner.honor.arenaCurrency == arenaBefore + 25);
        expectBonus(featured, 30, 5);
        expectBonus(finish(random: true), 15, 5);
        assert(winner.honor.arenaCurrency == arenaBefore + 25 && loser.honor.arenaCurrency == 0);
    }
}

/// Each stock Call to Arms event closes after the fourth day of its six-week cycle.
unittest
{
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;

    if (!haveRealData())
        return;
    auto visit = RealWorld.make();
    auto calendar = visit.context.calendar.gameEvents;
    enum long day = 86_400;
    foreach (id; [18, 19, 20, 21, 2053, 2054])
    {
        const event = calendar.events[cast(ushort) id];
        // Use the third cycle, after the 2016 autumn clock change and before the following spring.
        const active = calendar.windowAt(cast(short) id, event.start + 2 * 42 * day + day);
        assert(active.active, "the archived calendar has a weekend on that date");
        ushort[] started, stopped;
        const end = active.start + 4 * day;
        calendar.update(end - 1, started, stopped);
        assert(calendar.isActive(event.id));
        calendar.update(end, started, stopped);
        assert(!calendar.isActive(event.id), "the Call to Arms bonus ends after 96 hours");
    }
}

/// At the highest level a quest pays the larger of its money and its experience's (six copper a point).
unittest
{
    if (!haveRealData())
        return;
    enum uint northrend = 571, slavesToSaronite = 13_300, readingTheMeters = 11_900;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80);
    auto hero = party.heroes[0].session.character;
    uint paid(uint id)
    {
        const quest = party.w.context.worldData.quests.quest(id);
        const before = hero.state.money.amount;
        hero.quests.rewardQuest(*quest, 0);
        return hero.state.money.amount - before;
    }
    const daily = paid(slavesToSaronite);
    assert(daily == 132_300, format!"%s for 7g 40s or 22,050 experience"(daily)); // 13g 23s: Wowpedia's page of it
    const older = paid(readingTheMeters);
    assert(older == 120_600, format!"%s for 20,100 experience"(older));
}

/// Scholomance's quests can begin; a quest that only leads the way waits for what its target asks, and bars it meanwhile.
unittest
{
    import dmangos.world.character.quests : QuestState;

    if (!haveRealData())
        return;
    enum uint northrend = 571, krastinov = 5382;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80);
    auto hero = party.heroes[0].session.character;
    const quests = party.w.context.worldData.quests;
    assert(hero.quests.satisfyPrevious(*quests.quest(krastinov)), "Doctor Krastinov's quest is closed");
    uint target;
    foreach (id, ref quest; quests.quests)
        if (quest.leadIns.length && hero.quests.canTake(quest) && hero.quests.canTake(*quests.quest(quest.leadIns[0])))
        {
            target = id;
            break;
        }
    assert(target, "no such pair a paladin may take");
    const main = *quests.quest(target), lead = *quests.quest(main.leadIns[0]);
    hero.quests.statusOf(lead.id).status = QuestState.incomplete;
    assert(!hero.quests.canTake(main), format!"%s offered while %s is in the log"(main.id, lead.id));
    hero.quests.statusOf(lead.id).status = QuestState.none;
    hero.quests.statusOf(main.id).status = QuestState.incomplete;
    assert(!hero.quests.canTake(lead), format!"%s offered once %s is taken"(lead.id, main.id));
}

/// The quest named as the first must be done, though others lead to it as well.
unittest
{
    import dmangos.world.character.quests : QuestState;

    if (!haveRealData())
        return;
    enum uint northrend = 571;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80);
    auto hero = party.heroes[0].session.character;
    const quests = party.w.context.worldData.quests;
    uint checked;
    foreach (id, ref quest; quests.quests)
    {
        if (quest.prevQuestId <= 0 || quest.prevQuests.length < 2 || quests.quest(quest.prevQuestId) is null)
            continue;
        ++checked;
        foreach (prev; quest.prevQuests)
            if (prev > 0 && prev != quest.prevQuestId)
            {
                auto done = &hero.quests.statusOf(prev);
                done.status = QuestState.complete;
                done.rewarded = true;
            }
        if (!hero.quests.questRewarded(quest.prevQuestId))
            assert(!hero.quests.satisfyPrevious(quest), format!"%s without %s"(id, quest.prevQuestId));
    }
    assert(checked > 20);
}

/// No Mercy! counts the players killed in Icecrown, and there alone.
unittest
{
    import dmangos.world.character.quests : QuestState;

    if (!haveRealData())
        return;
    enum uint northrend = 571, noMercy = 13_233, icecrown = 210;
    auto party = new Scene(northrend, Position(7500, 2000, 500), [classPaladin], 80);
    auto hero = party.heroes[0].session.character;
    const quest = party.w.context.worldData.quests.quest(noMercy);
    assert(quest !is null && quest.playersToKill == 15);
    const slot = hero.quests.questSlot(0);
    hero.quests.setSlot(slot, noMercy);
    hero.quests.statusOf(noMercy).status = QuestState.incomplete;
    hero.state.data.zone = icecrown + 1;
    hero.quests.killedPlayer();
    assert(hero.quests.statusOf(noMercy).mobCount[0] == 0);
    hero.state.data.zone = icecrown;
    foreach (i; 0 .. 14)
        hero.quests.killedPlayer();
    assert(hero.quests.questState(noMercy) == QuestState.incomplete);
    hero.quests.killedPlayer();
    assert(hero.quests.questState(noMercy) == QuestState.complete);
}

/// The Eye of Dominion and the Archivum Console offer their choices to who has the quest.
unittest
{
    import dmangos.world.character.quests : QuestState;

    if (!haveRealData())
        return;
    enum uint northrend = 571, matchmaker = 13_147, eyeMenu = 10_111, console = 10_368, hodirsSigil = 13_609;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80);
    auto hero = party.heroes[0].session.character;
    auto npcs = party.w.context.worldData.npcs;
    bool offered(uint menu, size_t option)
    {
        return hero.npcs.conditionMet(npcs.options[menu][option].conditionId);
    }
    void take(uint quest)
    {
        hero.quests.setSlot(hero.quests.questSlot(0), quest);
        hero.quests.statusOf(quest).status = QuestState.incomplete;
    }
    assert(!offered(eyeMenu, 0));
    take(matchmaker);
    assert(offered(eyeMenu, 0));
    take(hodirsSigil);
    assert(!offered(console, 0) && offered(console, 1) && !offered(console, 2));
}

/// An Ice Stone's choice brings its lieutenant, and the Witchbane Torch wakes Zelfrax, who comes to fight.
unittest
{
    import core.time : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.npchandlers : GossipItem;
    import dmangos.world.objects.gameobject : GameObject;

    if (!haveRealData())
        return;
    enum uint kalimdor = 1, iceStone = 188_049, stoneMenu = 9213, lieutenant = 26_116;
    enum uint zelfrax = 23_864, jarl = 4792;
    auto shore = new Scene(kalimdor, Position(4203, 1141, 8.7), [classPaladin], 80, withTerrain: true);
    auto hero = shore.heroes[0].session.character;
    GameObject stone;
    foreach (o; hero.map.objectsNear(hero.state.position, 30))
        if (auto go = cast(GameObject) o)
            if (go.template_.entry == iceStone)
                stone = go;
    if (stone !is null) // (it stands at Midsummer)
    {
        hero.npcs.gossipMenuId = stoneMenu;
        hero.npcs.gossipItems = [GossipItem(optionId: 1, actionMenu: -1, id: 0)];
        hero.objects.onGossipSelect(stone, 0);
        assert(shore.runUntil(() => shore.find(lieutenant) !is null, 5.seconds), shore.seen());
    }

    auto hill = new Scene(kalimdor, Position(-2967, -3871, 33.1), [classPaladin], 80, withTerrain: true); // (on the dock)
    auto witness = hill.heroes[0].session.character;
    hill.the(jarl);
    enum uint setsTorch = 42_521;
    hill.castTriggered(0, setsTorch, witness.state.guid);
    assert(hill.runUntil(() => hill.find(zelfrax) !is null, 30.seconds), hill.seen());
    auto giant = hill.the(zelfrax);
    assert(hill.runUntil(() => giant.ai.inCombat, 45.seconds), hill.seen());
}

/// Utgarde Keep: Dark Ranger Marrah comes to the Horde with her quests, and to no one else.
unittest
{
    import core.time : seconds;

    if (!haveRealData())
        return;
    enum uint utgardeKeep = 574, marrah = 24_137;
    enum ubyte raceOrc = 2, classWarrior = 1;
    const door = Position(153.789, -86.548, 12.551);
    auto horde = new Scene(utgardeKeep, door, [classWarrior], 80, race: raceOrc);
    horde.run(2.seconds);
    assert(horde.find(marrah) !is null, horde.seen());
    auto alliance = new Scene(utgardeKeep, door, [classPaladin], 80);
    alliance.run(2.seconds);
    assert(alliance.find(marrah) is null, alliance.seen());
}

private struct Gear
{
    ItemTemplate* head, other;

    void setLevel(uint level, int headOffset = 0)
    {
        head.details.itemLevel = cast(uint)(cast(int) level + headOffset);
        other.details.itemLevel = level;
    }
}

private Gear equipForQueue(PlayerState state)
{
    auto inventory = state.inventory;
    auto ignored = new ItemTemplate;
    ignored.details.itemLevel = 300;
    uint guid = cast(uint)(state.guid * 100);
    ignored.stackable = 1;
    foreach (slot; [equipmentSlotBody, equipmentSlotOffhand, equipmentSlotRanged, equipmentSlotTabard])
        inventory.equip(itemPos(inventorySlotBag0, slot), new Item(++guid, ignored, state.guid));
    inventory.store([ItemPosCount(itemPos(inventorySlotBag0, inventorySlotItemStart), 1)],
        new Item(++guid, ignored, state.guid));
    assert(inventory.finderItemLevel() == 0, "the four excluded slots and items in bags do not count");
    Gear gear = Gear(new ItemTemplate, new ItemTemplate);
    gear.head.details.itemLevel = 300;
    inventory.equip(itemPos(inventorySlotBag0, equipmentSlotHead), new Item(++guid, gear.head, state.guid));
    assert(inventory.finderItemLevel() == 20, "the other fourteen slots are counted as zero");
    foreach (ubyte slot; equipmentSlotHead + 1 .. equipmentSlotEnd)
        if (inventory.equipped(slot) is null)
            inventory.equip(itemPos(inventorySlotBag0, slot), new Item(++guid, gear.other, state.guid));
    return gear;
}

private uint lockReason(ref ByteReader r, uint slot)
{
    uint reason;
    foreach (_; 0 .. r.read!uint)
    {
        const listed = r.read!uint, why = r.read!uint;
        if (listed == slot)
            reason = why;
    }
    return reason;
}

private uint playerLock(ref TestClient player, uint slot)
{
    player.write(Opcode.CMSG_LFD_PLAYER_LOCK_INFO_REQUEST, null);
    auto r = ByteReader(bodyOf(player.read(), Opcode.SMSG_LFG_PLAYER_INFO));
    foreach (_; 0 .. r.read!ubyte)
    {
        r.skip(21); // random reward: slot, done, money, XP, variable money and XP
        r.skip(r.read!ubyte * 12); // item, display and count
    }
    return lockReason(r, slot);
}

private void finderStatus(ref TestClient player, uint slot = 0, bool grouped = false, bool queued = false)
{
    import dmangos.protocol.dungeonfinder : UpdateType;

    player.write(Opcode.CMSG_LFG_GET_STATUS, null);
    const packets = player.read();
    const pane = grouped ? Opcode.SMSG_LFG_UPDATE_PARTY : Opcode.SMSG_LFG_UPDATE_PLAYER;
    const cleared = grouped ? Opcode.SMSG_LFG_UPDATE_PLAYER : Opcode.SMSG_LFG_UPDATE_PARTY;
    assert(bodyOf(packets, cleared) == [UpdateType.status, 0]);
    auto active = ByteReader(bodyOf(packets, pane));
    assert(active.read!ubyte == UpdateType.status && active.read!ubyte == (slot != 0));
    if (slot)
    {
        if (grouped)
            assert(active.read!ubyte == queued); // past the role check
        assert(active.read!ubyte == queued);
        active.skip(grouped ? 5 : 2);
        assert(active.read!ubyte == 1 && active.read!uint == slot && active.readCString().length == 0);
    }
    assert(active.empty);
}

private void join(ref TestClient player, uint slot)
{
    player.write(Opcode.CMSG_LFG_JOIN, ClientLfgJoin(roles: DungeonRole.tank, slots: [slot]));
}

private void leave(ref TestClient player)
{
    player.write(Opcode.CMSG_LFG_LEAVE, null);
    player.read();
}

private void finishPrerequisite(ref TestClient player, uint quest)
{
    if (quest)
        player.session.character.state.questStatus[quest] = QuestStatus(quest, QuestState.complete, rewarded: true);
}

/// Gear locks in the client lock pane, specific queues and the random heroic pool.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    const world = w.context.worldData;
    const client = w.context.clientData;
    auto lead = w.character(900, "Finderlead", 1, 80, []);
    auto member = w.character(901, "Findermate", 1, 80, []);
    auto leadGear = equipForQueue(lead.session.character.state);
    auto memberGear = equipForQueue(member.session.character.state);
    auto queue = &w.context.groupService.dungeonFinder.queue;
    enum uint nexusHeroic = 226, nexusNormal = 225;
    const nexus = client.lfgDungeons.lookup(nexusHeroic);
    const normal = client.lfgDungeons.lookup(nexusNormal).slot;
    assert(playerLock(lead, normal) == 0, "normal Nexus has no gear lock");
    finderStatus(lead);
    join(lead, normal);
    lead.read();
    finderStatus(lead, normal, queued: true);
    leave(lead);

    // Both difficulties of the Trial of the Champion and the Frozen Halls have their own requirement rows.
    immutable uint[2][] cases = [[nexusHeroic, 180], [245, 200], [249, 200], [251, 200], [252, 200],
        [253, 200], [254, 200], [255, 219], [256, 219]];
    foreach (ref test; cases)
    {
        const row = client.lfgDungeons.lookup(test[0]);
        const level = test[1];
        const trigger = world.mapEntranceTrigger(cast(uint) row.mapId, client);
        const quest = row.difficulty ? trigger.requiredQuestHeroic : trigger.requiredQuest;
        leadGear.setLevel(level, -1); // one point below the required total across fifteen slots
        assert(playerLock(lead, row.slot) == LockReason.gearTooLow);
        join(lead, row.slot);
        auto denied = ByteReader(bodyOf(lead.read(), Opcode.SMSG_LFG_JOIN_RESULT));
        assert(denied.read!uint == JoinResult.noSlotsPlayer && queue.ticketOf(900) is null);

        leadGear.setLevel(level);
        if (quest && !lead.session.character.quests.questRewarded(quest))
            assert(playerLock(lead, row.slot) == LockReason.questNotCompleted, "gear does not waive the entrance quest");
        finishPrerequisite(lead, quest);
        finishPrerequisite(member, quest);
        foreach (offset; [0u, 1])
        {
            leadGear.setLevel(level + offset);
            assert(playerLock(lead, row.slot) == 0);
            join(lead, row.slot);
            auto accepted = ByteReader(bodyOf(lead.read(), Opcode.SMSG_LFG_JOIN_RESULT));
            assert(accepted.read!uint == JoinResult.ok && queue.ticketOf(900).dungeons == [row.id]);
            leave(lead);
        }
    }

    w.db.saveDungeonDifficulty(900, 1);
    const saved = w.context.dungeons.instanceFor(900, cast(uint) nexus.mapId);
    assert(saved && playerLock(lead, nexus.slot) == LockReason.raidLocked);
    w.context.dungeons.resetInstance(saved);
    w.db.saveDungeonDifficulty(900, 0);

    lead.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("Findermate"));
    member.read();
    member.write(Opcode.CMSG_GROUP_ACCEPT, null);
    lead.read();
    member.read();
    assert(w.context.groups.of(900).members.length == 2);
    finderStatus(member, grouped: true);
    join(lead, normal);
    member.read();
    finderStatus(member, normal, grouped: true);
    member.write(Opcode.CMSG_LFG_SET_ROLES, ClientLfgSetRoles(DungeonRole.damage));
    member.read();
    finderStatus(member, normal, grouped: true, queued: true);
    leave(lead);
    member.read();

    leadGear.setLevel(230);
    foreach (ref test; cases)
    {
        const row = client.lfgDungeons.lookup(test[0]);
        memberGear.setLevel(test[1], -1);
        join(lead, row.slot);
        member.write(Opcode.CMSG_LFG_SET_ROLES, ClientLfgSetRoles(DungeonRole.damage));
        auto denied = ByteReader(bodyOf(lead.read(), Opcode.SMSG_LFG_JOIN_RESULT));
        assert(denied.read!uint == JoinResult.noSlotsParty && queue.ticketOf(900) is null);
        denied.skip(4); // join result's extra reason
        const count = denied.read!ubyte;
        assert(count == 2);
        foreach (_; 0 .. count)
        {
            const guid = denied.read!ulong;
            assert(lockReason(denied, row.slot) == (guid == 901 ? LockReason.gearTooLow : 0));
        }
        member.read();

        memberGear.setLevel(test[1]);
        join(lead, row.slot);
        member.write(Opcode.CMSG_LFG_SET_ROLES, ClientLfgSetRoles(DungeonRole.damage));
        auto accepted = ByteReader(bodyOf(lead.read(), Opcode.SMSG_LFG_JOIN_RESULT));
        assert(accepted.read!uint == JoinResult.ok && queue.ticketOf(900).dungeons == [row.id]);
        leave(lead);
        member.read();
    }

    // A mixed group can still queue for the random pool's lower-threshold heroics.
    memberGear.setLevel(180);
    join(lead, client.lfgDungeons.lookup(262).slot);
    member.write(Opcode.CMSG_LFG_SET_ROLES, ClientLfgSetRoles(DungeonRole.damage));
    auto accepted = ByteReader(bodyOf(lead.read(), Opcode.SMSG_LFG_JOIN_RESULT));
    assert(accepted.read!uint == JoinResult.ok);
    auto options = queue.ticketOf(900).dungeons;
    assert(options.canFind(nexusHeroic));
    foreach (ref test; cases[1 .. $])
        assert(!options.canFind(test[0]), "the undergeared member excludes higher-threshold dungeons");
}

/// Party locks use each member's current owner, including after a handoff or a lost reply.
unittest
{
    import core.time : seconds;
    import std.typecons : No;
    import dmangos.cluster.protocol : DungeonFinderOrder, DungeonOrder, GroupCommand, PresenceEntry;
    import dmangos.world.social.group : Groups;
    import dmangos.world.tests.testclient : TestPlayerRelay, opcodesOf;

    if (!haveRealData())
        return;
    auto w = RealWorld.make(), worker = RealWorld.make();
    worker.context.database = w.db;
    auto relay = new TestPlayerRelay(w.context, worker.context);
    auto lead = w.character(900, "Finderlead", 1, 80, []);
    auto moving = w.character(901, "Findermate", 1, 80, []);
    auto local = w.character(902, "Finderlocal", 1, 80, []);

    lead.write(Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST, null);
    assert(bodyOf(lead.read(), Opcode.SMSG_LFG_PARTY_INFO) == [0]);
    foreach (mate; [&moving, &local])
    {
        lead.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName(mate.session.character.state.name));
        mate.read();
        mate.write(Opcode.CMSG_GROUP_ACCEPT, null);
        mate.read();
        lead.read();
    }

    const heroic = w.context.clientData.lfgDungeons.lookup(226).slot;
    void expectLocks(uint[ulong] expected)
    {
        const packets = lead.read();
        size_t count;
        foreach (packet; packets)
            count += packet.opcode == Opcode.SMSG_LFG_PARTY_INFO;
        assert(count == 1, "one complete response to the party lock request");
        auto body = ByteReader(bodyOf(packets, Opcode.SMSG_LFG_PARTY_INFO));
        assert(body.read!ubyte == expected.length);
        foreach (_; 0 .. expected.length)
        {
            const guid = body.read!ulong;
            assert((guid in expected) && lockReason(body, heroic) == expected[guid]);
            expected.remove(guid);
        }
        assert(body.empty);
    }

    lead.write(Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST, null);
    expectLocks([901UL: LockReason.gearTooLow, 902UL: LockReason.gearTooLow]);
    const party = Groups.stateOf(w.context.groups.of(900));
    worker.context.groups.mirror(party);
    assert(moving.session.character.migrateTo(worker.context.nodeId));
    assert(relay.remote.character !is null && w.context.onlinePlayer(901) is null);
    auto moved = relay.remote.character.state;
    w.context.remotePlayers.presence(worker.context.nodeId, No.full,
        [PresenceEntry(guid: moved.guid, name: moved.name, level: cast(ubyte) moved.level)], null);
    auto gear = equipForQueue(moved);
    gear.setLevel(180);
    worker.context.cluster.forwardGroup = (const ref GroupCommand reply) {
        w.context.groupService.run(reply, worker.context.nodeId);
    };
    DungeonFinderOrder pending;
    w.context.groupService.dungeonOrderElsewhere = (ushort node, const ref DungeonFinderOrder order) {
        assert(node == worker.context.nodeId && order.order == DungeonOrder.locks && order.player == 901);
        pending = order;
    };

    lead.write(Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST, null);
    const late = pending;
    assert(late.query && !opcodesOf(lead.read()).canFind(Opcode.SMSG_LFG_PARTY_INFO));
    w.now += 3.seconds;
    w.context.groupService.meetingStonesTick(0.seconds);
    expectLocks([902UL: LockReason.gearTooLow]);

    lead.write(Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST, null);
    assert(pending.query != late.query);
    worker.context.groupService.dungeonOrderHere(late);
    assert(!opcodesOf(lead.read()).canFind(Opcode.SMSG_LFG_PARTY_INFO));
    worker.context.groupService.dungeonOrderHere(pending);
    expectLocks([901UL: 0u, 902UL: LockReason.gearTooLow]);

    gear.setLevel(180, -1);
    lead.write(Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST, null);
    worker.context.groupService.dungeonOrderHere(pending);
    expectLocks([901UL: LockReason.gearTooLow, 902UL: LockReason.gearTooLow]);
    assert(w.context.groupService.dungeonFinder.queue.tickets.length == 0);
}
