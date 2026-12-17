/// 3.3.5a's everyday rules around the character: a failed quest taken again, dice, jumps within a map with the pet and
/// guardians along, elementals that keep to their totem, and the calendar's clock over daylight saving.
module dmangos.world.tests.wrathserver;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;
import std.math : isNaN;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.scripting : seconds;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.realscriptkit_raids : Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;
import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase;

/// A path's facing of 100 is none.
unittest
{
    import dmangos.world.creatures.motion : pathFacing;

    assert(pathFacing(100).isNaN && pathFacing(0) == 0 && pathFacing(3.5f) == 3.5f);
}

/// A daily event keeps its hour on the clock when the clock goes an hour forward.
unittest
{
    import dmangos.world.events.gameevents : GameEvent, ScheduleType;

    enum long start = 1_577_880_000, june = start + 160 * 86_400;
    auto event = GameEvent(1, ScheduleType.date, start, 1_924_948_800, 1440, 120);
    assert(event.activeAt(june + 60) && !event.activeAt(june - 1800));
    assert(event.activeAt(june - 1800, 3600) && !event.activeAt(june + 90 * 60, 3600));
}

/// A failed quest is offered again and taken again in its own line of the log.
unittest
{
    import dmangos.world.character.quests : Quest, QuestState;

    enum uint questId = 9302;
    auto db = newDatabase();
    auto world = newCreationContext(db);
    auto client = loggedIn(world, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    Quest timed = {id: questId, method: 2, minLevel: 1, maxLevel: 80, questLevel: 1, title: "Against the clock"};
    timed.specialFlags = 0;
    timed.reqItemId[0] = 25;
    timed.reqItemCount[0] = 5;
    world.worldData.quests.quests[questId] = timed;
    world.worldData.quests.link();
    auto quests = client.session.character.quests;
    const quest = world.worldData.quests.quest(questId);
    assert(quests.satisfyStatus(*quest));
    quests.add(*quest, 0);
    assert(quests.questState(questId) == QuestState.incomplete && !quests.satisfyStatus(*quest));
    quests.failQuest(questId);
    assert(quests.questState(questId) == QuestState.failed && quests.satisfyStatus(*quest));
    quests.add(*quest, 0);
    assert(quests.questState(questId) == QuestState.incomplete);
}

/// Dice of up to a million sides, as the client offers; no more.
unittest
{
    auto db = newDatabase();
    auto world = newCreationContext(db);
    auto client = loggedIn(world, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    foreach (highest; [1_000_000u, 1_000_001u])
    {
        client.read();
        ByteWriter roll;
        roll.put(1u);
        roll.put(highest);
        client.write(Opcode.MSG_RANDOM_ROLL, roll.data);
        bool rolled;
        foreach (packet; client.read())
            rolled = rolled || packet.opcode == Opcode.MSG_RANDOM_ROLL;
        assert(rolled == (highest == 1_000_000));
    }
}

private enum uint northrend = 571;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);

/// A jump within the map: the pet comes along, as hurt as it was.
unittest
{
    if (!haveRealData())
        return;
    enum uint summonImp = 688;
    enum ubyte warlock = 9;
    auto scene = new Scene(northrend, arena, Race(1), warlock, 80);
    scene.castTriggered(0, summonImp, scene.hero.guid);
    scene.run(1.seconds);
    auto me = scene.heroes[0].session.character;
    auto pet = me.pets.ownPet;
    assert(pet !is null);
    const hurt = pet.values.maxHealth / 2;
    pet.values.setHealth(hurt);
    jump(scene);
    pet = me.pets.ownPet;
    assert(pet !is null && pet.alive && pet.position.distanceSq(me.state.position) < 20 ^^ 2);
    assert(pet.values.health < pet.values.maxHealth * 3 / 4, "not healed by it");
}

/// The first character jumps forty yards within its map.
private void jump(Scene scene)
{
    import dmangos.world.session.packets : ClientTeleportAck;

    auto me = scene.heroes[0].session.character;
    const to = Position(arena.x + 40, arena.y, arena.z);
    assert(me.travel.commandTeleport(northrend, to));
    scene.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
    scene.run(1.seconds);
    assert(me.state.position.distanceSq(to) < 1);
}

/// The elemental of a totem stays by the totem when the shaman jumps away.
unittest
{
    if (!haveRealData())
        return;
    enum uint fireElementalTotem = 2894, greaterFireElemental = 15_438;
    enum ubyte shaman = 7;
    auto scene = new Scene(northrend, arena, Race(2), shaman, 80);
    scene.castTriggered(0, fireElementalTotem, scene.hero.guid);
    scene.run(3.seconds);
    auto me = scene.heroes[0].session.character;
    auto totems = me.pets.ownTotems;
    assert(totems.length == 1, "the totem stands");
    assert(me.guardians.ownGuardians().length == 1, "the elemental came");
    const place = totems[0].position;
    jump(scene);
    scene.run(3.seconds);
    bool found;
    foreach (guardian; me.guardians.ownGuardians())
        if (guardian.template_.entry == greaterFireElemental)
        {
            found = true;
            assert(guardian.position.distanceSq(place) < 15 ^^ 2, "by its totem");
        }
    assert(found, "the elemental stayed");
}

/// `.learn all` at level 80: the trainers' last ranks and the class's weapons and armor, not another's.
unittest
{
    import dmangos.world.gm.learn : learnAllSpells;

    if (!haveRealData())
        return;
    enum ubyte warrior = 1, deathKnight = 6;
    enum uint heroicStrike13 = 47_450, mortalStrike8 = 47_486, plateMail = 750, polearms = 200, wands = 5009,
        sigils = 52_665, icyTouch5 = 49_909, swords = 43;
    auto scene = new Scene(northrend, arena, Race(1), warrior, 80);
    auto me = scene.heroes[0].session.character;
    learnAllSpells(me, me.env.worldData);
    foreach (spell; [heroicStrike13, plateMail, polearms])
        assert(me.state.knowsSpell(spell), format!"a warrior knows %s"(spell));
    assert(!me.state.knowsSpell(mortalStrike8) && !me.state.knowsSpell(wands), "without the talent; no wands");
    assert(me.state.skillValue(swords)[0] == 400);

    auto other = new Scene(northrend, arena, Race(1), deathKnight, 80).heroes[0].session.character;
    enum uint icyTouch = 45_477; // (every Death Knight's from the start)
    other.spellbook.learn(icyTouch);
    learnAllSpells(other, other.env.worldData);
    foreach (spell; [icyTouch5, plateMail, sigils])
        assert(other.state.knowsSpell(spell), format!"a Death Knight knows %s"(spell));

    import std.typecons : No;
    import dmangos.world.character.inventory : InventoryResult;

    enum uint sigilOfTheHangedMan = 50_459;
    enum ubyte relicSlot = 17;
    ushort dest;
    assert(other.state.inventory.canEquipNew(relicSlot, dest, sigilOfTheHangedMan, No.swap) == InventoryResult.ok,
        "a Death Knight wears sigils");
}
