/// Netherstorm's scripts on build 8606 and the imported world: a manaforge's shutdown done and aborted, Commander
/// Dawnforge's scene, Maxx A. Million's walk, the Protectorate Demolitionist's disruptor, Salhadaar woken, Captain
/// Saeed's charge on Dimensius, the Deathblow to the Legion.
module dmangos.world.tests.realrules_netherstorm;
version (ClientTbc):

import std.format : format;
import dmangos.bytes : ByteWriter;
import dmangos.world.character.quests : QuestState;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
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

/// Player `who` takes quest `quest` (as if from its giver).
private void giveQuest(Party p, uint quest, size_t who = 0)
{
    auto me = p.players[who].character;
    const q = p.world.worldData.quests.quest(quest);
    assert(q !is null, format!"no quest %s"(quest));
    me.quests.add(*q);
}

private QuestState questState(Party p, uint quest, size_t who = 0)
{
    auto me = p.players[who].character;
    if (auto s = quest in me.state.questStatus)
        return s.status;
    return QuestState.none;
}

private GameObject objectOf(Party p, uint entry)
{
    foreach (one; p.map.objectsNear(p.players[0].character.state.position, 300))
        if (auto go = cast(GameObject) one)
            if (go.spawn.entry == entry)
                return go;
    assert(false, format!"no object %s"(entry));
}

/// The first player talks to `npc` (a creature or an object): its menu (`CMSG_GOSSIP_HELLO`, or for an object its
/// use), or its option `option`.
private void talk(Party p, ulong npc, int option = -1, bool isObject = false)
{
    ByteWriter b;
    b.put(npc);
    if (option >= 0)
    {
        b.put(uint(0));
        b.put(uint(option));
    }
    Opcode op = option >= 0 ? Opcode.CMSG_GOSSIP_SELECT_OPTION : isObject ? Opcode.CMSG_GAMEOBJ_USE
        : Opcode.CMSG_GOSSIP_HELLO;
    p.players[0].fromHome(cast(ushort) op, b.data.dup);
    p.tick();
}

/// The quest giver's packet: `npc`'s script hears the first player took `quest`.
private void accepted(Party p, Creature npc, uint quest)
{
    import dmangos.scripting.api : EntityRef, QuestAccepted;

    giveQuest(p, quest);
    npc.ai.raiseFrom(QuestAccepted(EntityRef(p.players[0].character.state.guid), quest));
    p.tick();
}

/// Each player near `c`.
private void keepNear(Party p, Creature c)
{
    foreach (i; 0 .. p.players.length)
        p.move(i, Position(c.position.x + 2, c.position.y + i, c.position.z));
}

/// B'naar's shutdown: begun at its console, its technicians slain as they come, done; or one let channel, aborted.
private void bnaar(WorldData d, ClientData c, bool letOneChannel)
{
    auto p = party(d, c, Position(2915, 4187, 162));
    giveQuest(p, 10_299);
    p.players[0].character.gmActions.giveItem(29_366, 1);
    auto console = objectOf(p, 183_770);
    p.move(0, Position(console.position.x - 2, console.position.y, console.position.z));
    talk(p, console.guid, -1, isObject: true);
    talk(p, console.guid, 0); // "<Begin emergency shutdown.>"
    p.waitUntil(() => p.mobs(20_209).length > 0, 2, "the console's creature");
    p.waitUntil(() => p.heardWords(" Shutdown will complete in two minutes."), 5, "the warning");
    foreach (second; 0 .. 150)
    {
        foreach (m; p.map.creaturesNear(console.position, 80))
            if (m.alive && m.spawn.entry != 20_209 && m.spawn.entry != 18_857 && m.spawn.entry != 18_852
                && m.ai.inCombat && m.ai.hostVictim().guid != 0 && m.values.factionTemplate != 35)
                p.hit(m, m.values.health); // (the guards who turned on the player)
        foreach (t; p.mobs(20_218))
            if (!letOneChannel || second < 20)
                p.hit(t, t.values.health);
        foreach (t; 0 .. 10)
            p.tick();
        if (p.heard(17_900) || p.heard(17_886))
            break;
    }
    if (letOneChannel)
    {
        assert(p.heard(17_886), "a channel let run aborts the shutdown");
        assert(questState(p, 10_299) == QuestState.failed, "the quest failed");
    }
    else
    {
        assert(p.heard(17_900), format!"the shutdown complete (aborted: %s)"(p.heard(17_886)));
        assert(questState(p, 10_299) == QuestState.complete, "the console's credit");
    }
    p.waitUntil(() => p.mobs(20_209).length == 0, 3, "the console's creature gone");
}

private void dawnforge(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(2340, 2792, 133.1));
    giveQuest(p, 10_198);
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(34_603, me.state.guid); // Sunfury Disguise
    p.tick();
    const t = p.world.clientData.areaTriggers.lookup(4497);
    assert(t !is null, "area trigger 4497");
    p.move(0, Position(t.x, t.y, t.z));
    ByteWriter b;
    b.put(uint(4497));
    p.players[0].fromHome(Opcode.CMSG_AREATRIGGER, b.data.dup);
    p.waitUntil(() => p.heard(18_165), 6, "Dawnforge's orders");
    p.waitUntil(() => p.heard(18_166), 18, "Ardonis's answer");
    p.waitUntil(() => p.heard(19_185), 40, "the image's words");
    p.waitUntil(() => p.heard(19_191), 60, "the image going");
    p.waitUntil(() => p.heard(19_190), 25, "\"See to it, Ardonis!\"");
    assert(questState(p, 10_198) == QuestState.complete, "the quest's event");
}

private void maxx(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(3355, 3725, 141.5));
    auto m = p.mobs(19_589)[0];
    accepted(p, m, 10_191);
    foreach (second; 0 .. 600)
    {
        keepNear(p, m);
        foreach (t; 0 .. 10)
            p.tick();
        if (questState(p, 10_191) == QuestState.complete)
            break;
        assert(m.alive, format!"Maxx alive (second %s)"(second));
    }
    assert(p.heard(19_481), "his words at the start");
    assert(p.heard(19_484), "\"Proceed.\" after a machine");
    assert(questState(p, 10_191) == QuestState.complete, "the walk's event");
}

private void demolitionist(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(4017.9, 2325.0, 114.0));
    giveQuest(p, 10_406);
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(35_679, me.state.guid); // Protectorate Demolitionist
    p.waitUntil(() => p.mobs(20_802).length > 0, 3, "the demolitionist");
    auto dem = p.mobs(20_802)[0];
    foreach (second; 0 .. 400)
    {
        keepNear(p, dem);
        foreach (m; p.map.creaturesNear(dem.position, 40))
            if (m.alive && (m.spawn.entry == 20_458 || m.spawn.entry == 20_474 || (m.ai.inCombat
                && m.ai.hostVictim().guid == dem.guid)))
                p.hit(m, m.values.health);
        foreach (t; 0 .. 10)
            p.tick();
        if (questState(p, 10_406) == QuestState.complete)
            break;
        assert(dem.alive, format!"the demolitionist alive (second %s)"(second));
    }
    assert(p.heard(18_436), "the disruptor planted");
    assert(p.heard(18_437), "\"Done! Back up! Back up!\"");
    assert(questState(p, 10_406) == QuestState.complete, "the message delivered");
}

/// Kills whatever fights `ally` (or the party) within 40 yards of it, but those of `spare`.
private void clearAround(Party p, Creature ally, uint[] spare...)
{
    import std.algorithm.searching : canFind;

    foreach (m; p.map.creaturesNear(ally.position, 40))
        if (m.alive && m !is ally && m.ai.inCombat && !spare.canFind(m.spawn.entry))
        {
            const v = m.ai.hostVictim().guid;
            if (v == ally.guid || v == p.players[0].character.state.guid || v == p.players[1].character.state.guid
                || v == p.players[2].character.state.guid)
                p.hit(m, m.values.health);
        }
}

private void salhadaar(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(3870, 2490, 115));
    giveQuest(p, 10_408);
    p.waitUntil(() => p.mobs(20_454).length > 0, 3, "Salhadaar");
    auto king = p.mobs(20_454)[0];
    foreach (t; 0 .. 30)
        p.tick();
    auto me = p.players[0].character;
    assert(p.mobs(20_769).length == 3, format!"three balls (%s)"(p.mobs(20_769).length));
    assert(king.auras.find(35_515) !is null, "the balls' Tesla on him");
    foreach (ball; p.mobs(20_769))
    {
        p.move(0, Position(ball.position.x - 3, ball.position.y, ball.position.z));
        me.spells.castTriggeredAt(35_683, ball.guid); // Placing Protectorate Disruptor
        p.tick();
    }
    p.move(0, Position(king.position.x - 3, king.position.y, king.position.z));
    p.waitUntil(() => p.heard(18_443), 5, "his words, woken");
    p.waitUntil(() => king.ai.inCombat, 8, "he fights");
    p.waitUntil(() => p.sawCast(35_684), 2, "Salaadin's Overspark");
    foreach (second; 0 .. 120)
    {
        if (!king.alive)
            break;
        p.hit(king, king.values.maxHealth / 20);
        foreach (t; 0 .. 10)
            p.tick();
    }
    assert(!king.alive, "Salhadaar slain");
    assert(questState(p, 10_408) == QuestState.complete, "the kill's credit");
}

private void saeed(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(4262, 2102, 140.8));
    giveQuest(p, 10_439);
    auto captain = p.mobs(20_985)[0];
    talk(p, captain.guid);
    talk(p, captain.guid, 0); // "I am that fleshling, Saeed. Let's go!"
    p.waitUntil(() => p.heard(18_642), 2, "\"MOVE OUT!\"");
    foreach (second; 0 .. 400)
    {
        keepNear(p, captain);
        clearAround(p, captain, 19_554);
        foreach (t; 0 .. 10)
            p.tick();
        if (p.heard(18_643))
            break;
        assert(captain.alive, format!"Saeed alive (second %s)"(second));
    }
    assert(p.heard(18_643), format!"at the door, his word awaited (at %s)"(captain.position));
    keepNear(p, captain);
    talk(p, captain.guid);
    talk(p, captain.guid, 0); // "I am ready! Let's finish Dimensius!"
    p.waitUntil(() => p.heard(18_644), 4, "the charge");
    auto dim = p.mobs(19_554)[0];
    foreach (second; 0 .. 400)
    {
        keepNear(p, captain);
        clearAround(p, captain, 19_554);
        foreach (t; 0 .. 10)
            p.tick();
        if (dim.ai.inCombat)
            break;
    }
    assert(p.heard(18_645), "his words to Dimensius");
    assert(dim.ai.inCombat, "Dimensius woken and fighting");
    p.hit(dim, dim.values.maxHealth * 3 / 10);
    p.waitUntil(() => p.heard(19_420), 3, "his hunger");
    p.waitUntil(() => p.mobs(21_780).length == 4, 3, "four spawn feeding him");
    foreach (t; 0 .. 120)
        p.tick();
    const rained = p.sawCast(37_399) || p.sawCast(37_405) || p.sawCast(37_397) || p.sawCast(37_396)
        || p.sawCast(37_409);
    assert(rained, "Shadow Rain while fed");
    foreach (s; p.mobs(21_780))
        p.hit(s, s.values.health);
    foreach (second; 0 .. 120)
    {
        if (!dim.alive)
            break;
        p.hit(dim, dim.values.maxHealth / 20);
        foreach (t; 0 .. 10)
            p.tick();
    }
    assert(!dim.alive, "Dimensius slain");
    p.waitUntil(() => p.heard(18_649), 6, "the victory");
    assert(questState(p, 10_439) == QuestState.complete, "the quest's kill and credit");
}

private void deathblow(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(4798, 3780, 212));
    giveQuest(p, 10_409);
    const t = p.world.clientData.areaTriggers.lookup(4523);
    assert(t !is null, "area trigger 4523");
    p.move(0, Position(t.x, t.y, t.z));
    ByteWriter b;
    b.put(uint(4523));
    p.players[0].fromHome(Opcode.CMSG_AREATRIGGER, b.data.dup);
    p.waitUntil(() => p.mobs(18_537).length > 0, 2, "Adyen called");
    auto adyen = p.mobs(18_537)[0];
    p.tick();
    keepNear(p, adyen);
    talk(p, adyen.guid);
    talk(p, adyen.guid, 0); // "I'm ready, Adyen."
    // Both escorts have to reach their dialogue positions before Socrethar's timed exchange begins.
    enum uint socretharKind = 20_132, kaylaanKind = 20_794;
    foreach (second; 0 .. 240)
    {
        keepNear(p, adyen);
        // A demon that wanders into their way would hold them up, or kill one: not what this looks at.
        foreach (m; p.map.creaturesNear(adyen.position, 60))
            if (m.alive && m.ai.inCombat && !m.petOwner && m.spawn.entry != socretharKind
                && m.spawn.entry != kaylaanKind && m.summon.summoner == 0)
                p.hit(m, m.values.maxHealth);
        foreach (k; 0 .. 10)
            p.tick();
        if (p.mobs(20_794).length && p.mobs(20_794)[0].values.factionTemplate == 14)
            break;
    }
    assert(p.heard(18_389), "his offer to repent");
    assert(p.heard(18_394), "Kaylaan's words");
    assert(p.heard(18_407), "\"Slay these dogs, Kaylaan!\"");
    auto kaylaan = p.mobs(20_794)[0];
    assert(kaylaan.values.factionTemplate == 14, "Kaylaan turns hostile after the order");
    foreach (second; 0 .. 60)
    {
        if (p.heard(18_408))
            break;
        p.hit(kaylaan, kaylaan.values.maxHealth / 5);
        foreach (k; 0 .. 10)
            p.tick();
    }
    assert(kaylaan.alive, "Kaylaan cannot die");
    assert(p.sawCast(35_614), "Kaylan's Wrath");
    p.waitUntil(() => p.heard(18_400), 80, "Ishanah's offer");
    p.waitUntil(() => p.heard(18_405), 30, "Kaylaan turned back");
    p.waitUntil(() => p.heard(18_406), 20, "Socrethar's disgust");
    auto socrethar = p.mobs(20_132)[0];
    p.waitUntil(() => socrethar.ai.inCombat, 15, "Socrethar fights");
    foreach (second; 0 .. 120)
    {
        if (!socrethar.alive)
            break;
        p.move(0, Position(socrethar.position.x - 2, socrethar.position.y, socrethar.position.z));
        p.hit(socrethar, socrethar.values.maxHealth / 10);
        foreach (k; 0 .. 10)
            p.tick();
    }
    assert(!socrethar.alive, "Socrethar slain");
    p.waitUntil(() => questState(p, 10_409) == QuestState.complete, 3, "the Deathblow's event");
}

void checkNetherstorm(WorldData d, ClientData c)
{
    bnaar(d, c, letOneChannel: false);
    bnaar(d, c, letOneChannel: true);
    dawnforge(d, c);
    maxx(d, c);
    demolitionist(d, c);
    salhadaar(d, c);
    saeed(d, c);
    deathblow(d, c);
}
