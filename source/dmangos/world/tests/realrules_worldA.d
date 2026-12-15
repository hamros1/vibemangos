/// 2.4.3's world scripts on build 8606 and the imported world: an Ethereum prison opened, a Scryer guard's
/// banishment and exile, Area 52's neuralyzer, Haramad's teleporter, the Legion teleporter, Coilfang's waterfall.
module dmangos.world.tests.realrules_worldA;
version (ClientTbc):

import std.format : format;
import dmangos.bytes : ByteWriter;
import dmangos.world.character.quests : QuestState, QuestStatus;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject, GoLootState;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.encountertestparty : Party;

private enum uint outland = 530;

private Party party(WorldData d, ClientData c, Position at)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

private GameObject objectOf(Party p, uint entry)
{
    foreach (one; p.map.objectsNear(p.players[0].character.state.position, 300))
        if (auto go = cast(GameObject) one)
            if (go.spawn.entry == entry)
                return go;
    assert(false, format!"no object %s"(entry));
}

/// The first player walks into area trigger `id`.
private void enterTrigger(Party p, uint id)
{
    const t = p.world.clientData.areaTriggers.lookup(id);
    assert(t !is null, format!"area trigger %s"(id));
    p.move(0, Position(t.x, t.y, t.z));
    ByteWriter b;
    b.put(id);
    p.players[0].fromHome(Opcode.CMSG_AREATRIGGER, b.data.dup);
    p.tick();
}

/// The first player has quest `quest` under way (or, `rewarded`, done and handed in).
private void haveQuest(Party p, uint quest, bool rewarded = false)
{
    auto me = p.players[0].character;
    const q = p.world.worldData.quests.quest(quest);
    assert(q !is null, format!"no quest %s"(quest));
    me.quests.add(*q);
    if (rewarded)
        if (auto s = quest in me.state.questStatus)
        {
            s.status = QuestState.complete;
            s.rewarded = true;
        }
}

private float distanceTo(Party p, Position at)
{
    import std.math : sqrt;

    return sqrt(p.players[0].character.state.position.distanceSq(at));
}

/// A prison of the Ethereum's in Netherstorm opened: its prisoner becomes another, who thanks or fights.
private void prison(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(3966, 2432, 114.3));
    auto cell = objectOf(p, 184_418);
    Creature prisoner;
    foreach (m; p.map.creaturesNear(cell.position, 2))
        if (m.alive && m.spawn.entry == 20_520)
            prisoner = m;
    assert(prisoner !is null, "the prisoner in its cell");
    p.waitUntil(() => prisoner.auras.find(35_465) !is null, 2, "held (C_C_D)"); // as it first ticks
    p.world.objectScripts.gameObjectUsed(cell, p.map, p.players[0].character.state.guid);
    p.tick();
    p.waitUntil(() => prisoner.template_.entry != 20_520, 2, "freed, someone else");
    const rescued = prisoner.template_.entry >= 22_810 && prisoner.template_.entry <= 22_815;
    if (rescued)
        p.waitUntil(() => p.heard(20_435) || p.heard(20_436) || p.heard(20_437) || p.heard(20_438)
            || p.heard(20_439) || p.heard(20_440), 6, "the rescued one's thanks");
    else
        p.waitUntil(() => prisoner.ai.inCombat, 4, format!"%s turns on the player"(prisoner.template_.entry));
}

/// A Scryer Arcane Guardian fought: the player banished from Shattrath, then exiled out of the city.
private void scryerGuard(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-2050, 5506, 54.6));
    Creature guard;
    foreach (m; p.mobs(18_568))
        if (guard is null || m.position.distanceSq(p.players[0].character.state.position)
            < guard.position.distanceSq(p.players[0].character.state.position))
            guard = m;
    assert(guard !is null, "a Scryer Arcane Guardian");
    p.move(0, Position(guard.position.x + 2, guard.position.y, guard.position.z));
    p.hit(guard, 1);
    p.waitUntil(() => guard.ai.inCombat, 3, "the guard fights");
    auto me = p.players[0].character;
    p.waitUntil(() => me.state.auras.find(36_671) !is null, 9, "banished from Shattrath");
    p.waitUntil(() => distanceTo(p, Position(-1500.03, 5217.14, 32.46)) < 10, 12, "sent out of the city");
    assert(me.state.auras.find(39_533) !is null, "exiled");
}

private void triggers(WorldData d, ClientData c)
{
    // Area 52's gate: the neuralyzer.
    auto p = party(d, c, Position(3040, 3680, 143));
    enterTrigger(p, 4422);
    p.waitUntil(() => p.players[0].character.state.auras.find(34_400) !is null, 2, "neuralyzed");

    // Haramad's teleporter, on "Special Delivery to Shattrath City".
    p = party(d, c, Position(3080, 3640, 143));
    haveQuest(p, 10_280);
    enterTrigger(p, 4479);
    p.waitUntil(() => distanceTo(p, Position(-1810.465, 5323.083, -12.428)) < 5, 3, "at the Consortium");

    // The Legion teleporter, with "Gaining Access" done.
    p = party(d, c, Position(-3270, 2640, 63));
    haveQuest(p, 10_589, rewarded: true);
    enterTrigger(p, 4560);
    p.waitUntil(() => distanceTo(p, Position(-2833.09, 1949.89, 201.256)) < 5, 3, "at the Invasion Point");

    // Coilfang's waterfall parts.
    p = party(d, c, Position(790, 6870, -38));
    auto fall = objectOf(p, 184_212);
    enterTrigger(p, 4591);
    p.waitUntil(() => fall.lootState != GoLootState.ready, 2, "the waterfall parted");
}

void checkWorldA(WorldData d, ClientData c)
{
    prison(d, c);
    scryerGuard(d, c);
    triggers(d, c);
}
