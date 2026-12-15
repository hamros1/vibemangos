/**
 * Session tests of the quest rules CMaNGOS keeps and `dmangos.world.character.questhandlers` follows: "each of all"
 * exclusive groups, spell-cast and quest-complete-effect credit, the source item taken back, quests failed on
 * release, raid groups, and what the client is told of quest items it receives.
 */
module dmangos.world.tests.questruletests;

import std.typecons : Flag, No, Yes;

import dmangos.world.character.quests : questLogField;

version (unittest):

import core.time : MonoTime, msecs, seconds;
import std.algorithm.searching : canFind;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects : HighGuid, makeGuid;
import dmangos.world.session.opcodes;
import dmangos.world.character.player : PlayerState;
import dmangos.world.character.quests;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.spells.spellhandlers : testSpell;
import dmangos.world.spells.ids : DamageClass, ImplicitTarget;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata;
import dmangos.world.objects.updatefields;

/// A quest anyone of level 1 may take.
private Quest plainQuest(uint id)
{
    Quest q;
    q.id = id;
    q.method = 2;
    q.minLevel = 1;
    q.maxLevel = 255;
    q.questLevel = 1;
    q.title = "A quest";
    return q;
}

/**
 * A negative `ExclusiveGroup` ("each of all"): the quest they lead to is given only once every quest of the
 * group is done; a positive one ("one of all") lets the next in once one is done and keeps the others out.
 */
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto a = plainQuest(6001), b = plainQuest(6002), next = plainQuest(6003);
    a.exclusiveGroup = b.exclusiveGroup = -6001;
    a.nextQuestId = b.nextQuestId = 6003;
    context.worldData.quests.quests[a.id] = a;
    context.worldData.quests.quests[b.id] = b;
    context.worldData.quests.quests[next.id] = next;
    auto one = plainQuest(6011), other = plainQuest(6012), after = plainQuest(6013);
    one.exclusiveGroup = other.exclusiveGroup = 6011;
    one.nextQuestId = other.nextQuestId = 6013;
    context.worldData.quests.quests[one.id] = one;
    context.worldData.quests.quests[other.id] = other;
    context.worldData.quests.quests[after.id] = after;
    context.worldData.quests.link();

    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto session = client.session.character;
    auto me = cast(PlayerState) client.session.state;
    void done(uint id)
    {
        QuestStatus s;
        s.quest = id;
        s.status = QuestState.complete;
        s.rewarded = true;
        me.questStatus[id] = s;
    }
    const quests = context.worldData.quests;

    done(a.id);
    assert(!session.quests.canTake(*quests.quest(next.id)), "one of the two done: not yet");
    done(b.id);
    assert(session.quests.canTake(*quests.quest(next.id)), "both done");

    assert(session.quests.canTake(*quests.quest(other.id)));
    done(one.id);
    assert(session.quests.canTake(*quests.quest(after.id)), "one of all: one done is enough");
    assert(!session.quests.canTake(*quests.quest(other.id)), "and the other is shut");
}

/**
 * A spell cast at a quest's creature counts for an objective that names the spell (`ReqSpellCast`); a quest
 * completed by a spell effect (`SPELL_EFFECT_QUEST_COMPLETE`); the quest's source item is taken back when it
 * is abandoned; quest reward items are received, not made, and shown by the reward window, not in chat.
 */
unittest
{
    import dmangos.world.session.packets : ServerItemPushResult;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    enum uint sprinkle = 97801, finish = 97802;
    context.worldData.spells.byId[sprinkle] = testSpell(sprinkle, 3, ImplicitTarget.enemy, 0); // a dummy at the target
    context.worldData.spells.edit(sprinkle).casting.dmgClass = DamageClass.none;
    context.worldData.spells.byId[finish] = testSpell(finish, 16, ImplicitTarget.caster, 0); // SPELL_EFFECT_QUEST_COMPLETE
    context.worldData.spells.edit(finish).miscValue[0] = 6102;
    context.worldData.spells.edit(finish).casting.dmgClass = DamageClass.none;
    auto cast_ = plainQuest(6101);
    cast_.reqCreatureOrGoId[0] = creatureInnkeeper;
    cast_.reqCreatureOrGoCount[0] = 1;
    cast_.reqSpellCast[0] = sprinkle;
    cast_.srcItemId = itemJerky; // given with the quest
    cast_.srcItemCount = 2;
    cast_.rewItemId[0] = itemShirt;
    cast_.rewItemCount[0] = 1;
    auto event = plainQuest(6102);
    event.specialFlags = specialExplorationOrEvent;
    context.worldData.quests.quests[cast_.id] = cast_;
    context.worldData.quests.quests[event.id] = event;
    context.worldData.quests.link();

    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto session = client.session.character;
    auto me = cast(PlayerState) client.session.state;
    me.spells ~= [sprinkle, finish];
    session.quests.add(*context.worldData.quests.quest(cast_.id));
    session.quests.add(*context.worldData.quests.quest(event.id));
    const given = client.read();
    assert(me.inventory.count(itemJerky) == 2);
    const push = bodyOf(given, Opcode.SMSG_ITEM_PUSH_RESULT);
    assert(push !is null);
    auto r = ByteReader(push);
    r.read!ulong;
    assert(r.read!uint == 1 && r.read!uint == 0, "the source item: received, not created");

    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.movement.position = Position(-8947.95f, -132.49f, 83.53f, 0);
    session.spells.castSpell(sprinkle in context.worldData.spells.byId, SpellTargets(TargetFlags.unit, keeper.guid), No.triggered, 0);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_QUESTUPDATE_ADD_KILL) && me.questStatus[cast_.id].mobCount[0] == 1,
        "the cast counted");
    assert(me.questStatus[cast_.id].status == QuestState.complete);

    now += 2.seconds;
    session.spells.castSpell(finish in context.worldData.spells.byId, SpellTargets(TargetFlags.self, me.guid), No.triggered, 0);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_QUESTUPDATE_COMPLETE) && me.questStatus[event.id].explored,
        "the effect completes it");

    // Rewarded (the trainer ends it): the shirt is received, not created, with no chat line of its own.
    context.worldData.quests.creatureEnds[creatureTrainer] = [cast_.id];
    auto trainer = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    trainer.values.addFlags!UNIT_NPC_FLAGS(0x2);
    trainer.movement.position = Position(-8948.5f, -132.49f, 83.53f, 0);
    ByteWriter choose;
    choose.put(trainer.guid);
    choose.put(cast_.id);
    choose.put(0u);
    client.write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, choose.data);
    const rewarded = client.read();
    assert(opcodesOf(rewarded).canFind(Opcode.SMSG_QUESTGIVER_QUEST_COMPLETE) && me.inventory.count(itemShirt) >= 1);
    foreach (p; rewarded)
        if (p.opcode == Opcode.SMSG_ITEM_PUSH_RESULT)
        {
            auto pr = ByteReader(p.body_);
            pr.read!ulong;
            assert(pr.read!uint == 1 && pr.read!uint == 0 && pr.read!uint == 0, "received, not created, not in chat");
        }

    // Abandoned: the source item goes back.
    session.quests.add(*context.worldData.quests.quest(cast_.id)); // (rewarded, but taken again for the test)
    client.read();
    const jerky = me.inventory.count(itemJerky);
    assert(jerky >= 2);
    ByteWriter w;
    ubyte slot;
    foreach (ubyte i; 0 .. 20)
        if (me.values[questLogField(i, 0)] == cast_.id)
            slot = i;
    w.put(slot);
    client.write(Opcode.CMSG_QUESTLOG_REMOVE_QUEST, w.data);
    assert(me.inventory.count(itemJerky) == jerky - 2, "taken back");
}

/// A quest to be done alive (`QUEST_FLAGS_STAY_ALIVE`) fails when the player releases its spirit.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : worldSafeLocsFormat;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.data.worlddata : GraveyardLink, graveyardLinkKey;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.worldSafeLocs = typeof(context.editClientData.worldSafeLocs).parse(buildDbc(worldSafeLocsFormat,
        [dbcFixtureRow!worldSafeLocsFormat(7u, 0, bits(-9010), bits(-132), bits(83.5f))]), "WorldSafeLocs.dbc");
    context.worldData.graveyards[graveyardLinkKey(0, 1)] = [GraveyardLink(7, 0)];
    auto alive = plainQuest(6201), any = plainQuest(6202);
    alive.questFlags = questFlagStayAlive;
    alive.reqCreatureOrGoId[0] = creatureInnkeeper;
    alive.reqCreatureOrGoCount[0] = 1;
    any.reqCreatureOrGoId[0] = creatureInnkeeper;
    any.reqCreatureOrGoCount[0] = 1;
    context.worldData.quests.quests[alive.id] = alive;
    context.worldData.quests.quests[any.id] = any;
    context.worldData.quests.link();
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto session = client.session.character;
    auto me = cast(PlayerState) client.session.state;
    session.quests.add(*context.worldData.quests.quest(alive.id));
    session.quests.add(*context.worldData.quests.quest(any.id));
    client.read();

    MeleeDamage blow;
    blow.damage = 10_000;
    blow.outcome = MeleeHitOutcome.normal;
    session.unit.meleeHitBy(0xF130_0000_0000_0001, blow);
    client.read();
    assert(me.questStatus[alive.id].status == QuestState.incomplete, "dead, not yet released");
    client.write(Opcode.CMSG_REPOP_REQUEST, null);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_QUESTUPDATE_FAILED));
    assert(me.questStatus[alive.id].status == QuestState.failed && me.questStatus[any.id].status == QuestState.incomplete);
}

/// In a raid group, kills count only for raid quests (`QUEST_TYPE_RAID`); out of it, for all.
unittest
{
    import dmangos.world.character.loothandlers : killIt, lootableInnkeeper;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto party = plainQuest(6301), raid = plainQuest(6302);
    raid.type = 62;
    foreach (q; [&party, &raid])
    {
        q.reqCreatureOrGoId[0] = creatureInnkeeper;
        q.reqCreatureOrGoCount[0] = 2;
        context.worldData.quests.quests[q.id] = *q;
    }
    context.worldData.quests.link();
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto session = client.session.character;
    auto me = cast(PlayerState) client.session.state;
    session.quests.add(*context.worldData.quests.quest(party.id));
    session.quests.add(*context.worldData.quests.quest(raid.id));
    client.read();

    session.quests.killedMonster(creatureInnkeeper, 1);
    assert(me.questStatus[party.id].mobCount[0] == 1 && me.questStatus[raid.id].mobCount[0] == 1, "no group: both");
    auto group = context.groups.newGroup();
    group.addLeaderInvite(me.guid, me.data.name);
    group.create();
    group.convertToRaid();
    assert(context.groups.of(me.guid) is group && group.isRaid);
    session.quests.killedMonster(creatureInnkeeper, 1);
    assert(me.questStatus[party.id].mobCount[0] == 1 && me.questStatus[raid.id].mobCount[0] == 2, "a raid: the raid quest only");
}
