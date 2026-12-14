/// Outland's zone scripts on build 8606 and the imported world: Anchorite Barada's exorcism of Colonel Jules
/// (Hellfire), Fhwoor's run for the Ark of Ssslith (Zangarmarsh), Letoll's dig (Terokkar), Lump and Reth'hedron
/// (Nagrand).
module dmangos.world.tests.realrules_outland;
version (ClientTbc):

import std.format : format;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.character.quests : QuestState;
import dmangos.world.session.opcodes : Opcode;
import dmangos.bytes : ByteWriter;

private enum uint outland = 530;

private Party party(WorldData d, ClientData c, Position at)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

/// The first player takes quest `quest` (as if from its giver).
private void giveQuest(Party p, uint quest)
{
    auto me = p.players[0].character;
    const q = p.world.worldData.quests.quest(quest);
    assert(q !is null, format!"no quest %s"(quest));
    me.quests.add(*q);
}

private QuestState questState(Party p, uint quest)
{
    auto me = p.players[0].character;
    if (auto s = quest in me.state.questStatus)
        return s.status;
    return QuestState.none;
}

/// The first player talks to `npc`: its menu, or its option `option`.
private void talk(Party p, Creature npc, int option = -1)
{
    ByteWriter b;
    b.put(npc.guid);
    if (option >= 0)
    {
        b.put(uint(0));
        b.put(uint(option));
    }
    p.players[0].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION, b.data.dup);
    p.tick();
}

private void exorcism(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-705, 2750, 101.6));
    giveQuest(p, 10_935);
    auto barada = p.mobs(22_431)[0], jules = p.mobs(22_432)[0];
    talk(p, barada);
    talk(p, barada, 0); // "I am ready, Anchorite. Let us begin the exorcism."
    p.waitUntil(() => p.heard(20_400), 2, "her first words");
    p.waitUntil(() => p.heard(20_402), 10, "the demon's answer");
    p.waitUntil(() => p.sawCast(39_277), 12, "Barada commands, at Jules");
    p.waitUntil(() => jules.auras.find(39_284) !is null, 40, "Jules threatens");
    p.waitUntil(() => p.mobs(22_507).length > 0, 10, "the darkness released at her");
    foreach (second; 0 .. 200) // (the party burns the darkness as it comes)
    {
        assert(barada.alive, format!"Barada alive through the rite (second %s)"(second));
        foreach (dark; p.mobs(22_507))
            if (dark.alive)
                p.hit(dark, dark.values.health);
        foreach (t; 0 .. 10)
            p.tick();
        if (p.heard(20_419))
            break;
    }
    assert(p.sawCast(39_295), "Jules vomits");
    assert(p.heard(20_419), "her last words, the demon cast back");
    p.waitUntil(() => p.sawCast(39_321), 20, "Barada home, healing herself");
    p.waitUntil(() => jules.auras.find(39_283) !is null, 20, "Jules prone again");
    talk(p, jules);
    p.tick();
    assert(questState(p, 10_935) == QuestState.complete, "the exorcism's credit at Jules");
}

private void fhwoor(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(229, 8478, 17.9));
    auto f = p.mobs(17_877)[0];
    giveQuest(p, 9729);
    {
        import dmangos.scripting.api : EntityRef, QuestAccepted;

        f.ai.raiseFrom(QuestAccepted(EntityRef(p.players[0].character.state.guid), 9729)); // (as its giver's packet)
    }
    p.tick();
    p.waitUntil(() => p.heard(14_639), 2, "his words as he sets off");
    bool sawSsslith;
    foreach (second; 0 .. 900)
    {
        foreach (i; 0 .. p.players.length)
            p.move(i, Position(f.position.x + 2, f.position.y + i, f.position.z));
        foreach (m; p.map.creaturesNear(f.position, 40)) // (those fighting him slain)
            if (m !is f && m.alive && m.ai.inCombat && m.ai.hostVictim().guid == f.guid)
            {
                sawSsslith |= m.spawn.entry == 18_154;
                p.hit(m, m.values.health);
            }
        foreach (t; 0 .. 10)
            p.tick();
        if (p.heard(14_646))
            break;
        assert(f.alive, format!"Fhwoor alive (second %s, end words %s, Ssslith %s, quest %s)"(second, p.heard(14_646), sawSsslith, questState(p, 9729)));
    }
    assert(sawSsslith, "Ssslith's ambush");
    assert(p.heard(14_646), "his words at the end");
    assert(questState(p, 9729) == QuestState.complete, "the run's credit");
}

/// The first player takes quest `quest` from `giver` (its script hears of it, as from its giver's packet).
private void takeQuest(Party p, Creature giver, uint quest)
{
    import dmangos.scripting.api : EntityRef, QuestAccepted;

    giveQuest(p, quest);
    giver.ai.raiseFrom(QuestAccepted(EntityRef(p.players[0].character.state.guid), quest));
    p.tick();
}

/// The party keeps within reach of `ward` and slays what fights it, each second, till `done` or `seconds` pass.
private void escort(Party p, Creature ward, bool delegate() done, int seconds, string what)
{
    foreach (second; 0 .. seconds)
    {
        foreach (i; 0 .. p.players.length)
            p.move(i, Position(ward.position.x + 2, ward.position.y + i, ward.position.z));
        foreach (m; p.map.creaturesNear(ward.position, 40))
            if (m !is ward && m.alive && m.ai.inCombat && m.ai.hostVictim().guid == ward.guid)
                p.hit(m, m.values.health);
        foreach (t; 0 .. 10)
            p.tick();
        if (done())
            return;
        assert(ward.alive, format!"%s: alive (second %s)"(what, second));
    }
    assert(false, format!"%s: not done in %s seconds"(what, seconds));
}

private void letoll(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-3737, 5394, -4.0));
    auto l = p.mobs(22_458)[0];
    takeQuest(p, l, 10_922);
    p.waitUntil(() => p.heard(20_314), 2, "his words as they set off");
    escort(p, l, () => p.heard(20_331), 400, "Letoll to the dig");
    escort(p, l, () => p.heard(20_334), 30, "a researcher beside him at the dig (\"Wow... a drum.\")");
    escort(p, l, () => p.heard(20_348), 120, "his drumming");
    escort(p, l, () => p.heard(20_363), 60, "the Bone Sifter fought off, his thanks");
    assert(questState(p, 10_922) == QuestState.complete, "the dig's credit");
}

private void lump(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-2588, 6829, 33.9));
    auto l = p.mobs(18_351)[0];
    p.hit(l, 100);
    p.waitUntil(() => p.heard(15_278) || p.heard(15_279), 3, "his words at the fight");
    p.hit(l, l.values.health);
    p.tick();
    assert(l.alive, "Lump cannot be slain");
    p.waitUntil(() => p.heard(15_282), 2, "his surrender");
}

private void rethhedron(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-1474, 9730, 201.4));
    giveQuest(p, 11_090);
    auto r = p.mobs(22_357)[0];
    p.hit(r, 100);
    p.tick();
    p.hit(r, r.values.health - r.values.maxHealth / 3);
    p.waitUntil(() => p.heard(21_557), 2, "his words below 40%");
    p.hit(r, r.values.health);
    p.tick();
    assert(r.alive, "Reth'hedron cannot be slain");
    foreach (i; 0 .. p.players.length) // (the players by him on his way)
        p.move(i, Position(-1530, 9800, 199));
    p.waitUntil(() => p.heard(21_606), 30, "his words as he flees");
    p.waitUntil(() => questState(p, 11_090) == QuestState.complete, 40, "the credit at his flight's end");
}

void checkOutland(WorldData d, ClientData c)
{
    exorcism(d, c);
    fhwoor(d, c);
    letoll(d, c);
    lump(d, c);
    rethhedron(d, c);
}
