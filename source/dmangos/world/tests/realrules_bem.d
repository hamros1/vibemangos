/// Blade's Edge Mountains' scripts on build 8606 and the imported world: the Soulgrinder's ritual and Skulloc, the
/// Apexis Relic's game of colours, an ogre drawn to the Bloodmaul Brutebane Stout.
module dmangos.world.tests.realrules_bem;
version (ClientTbc):

import std.format : format;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.character.quests : QuestState;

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

/// Vim'gol's Cantation read at the pool: the Soulgrinder's ritual, the spirits woken one by one, Skulloc's shadow
/// grown until he wakes; his death ends it.
private void soulgrinder(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(3520, 5575, 0));
    giveQuest(p, 11_000);
    p.world.scriptedEvent(14_739, p.map, p.players[0].character.state.guid, 0);
    p.tick();
    assert(p.mobs(23_019).length == 1, "the Soulgrinder at its pool");
    auto grinder = p.mobs(23_019)[0];
    p.waitUntil(() => p.mobs(22_912).length >= 25, 2, "its spirits");
    p.waitUntil(() => p.mobs(22_910).length > 0, 20, "Skulloc at the second spirit");
    foreach (second; 0 .. 200) // (the party slays the spirits that fall on it)
    {
        foreach (s; p.mobs(22_912))
            if (s.ai.inCombat)
                p.hit(s, s.values.health);
        foreach (t; 0 .. 10)
            p.tick();
        if (p.heard(20_726))
            break;
        assert(grinder.alive, format!"the Soulgrinder alive (second %s)"(second));
    }
    assert(p.heard(20_726), "Skulloc wakes");
    assert(p.sawCast(39_947), "his last shadow");
    auto skulloc = p.mobs(22_910)[0];
    foreach (t; 0 .. 70)
        p.tick();
    p.hit(skulloc, skulloc.values.health);
    p.waitUntil(() => p.mobs(23_019).length == 0, 5, "the Soulgrinder gone with Skulloc");
    assert(questState(p, 11_000) != QuestState.failed, "the quest not failed");
}

/// The Apexis Relic: its bunny's game started, it shows a colour; the player plays it back and the level is done.
private void apexisRelic(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(1908, 7372, 369.8));
    auto bunny = p.mobs(22_923)[0];
    foreach (b; p.mobs(22_923))
        if (b.position.distanceSq(Position(1911.61, 7374.96, 369.72)) < bunny.position.distanceSq(Position(1911.61, 7374.96, 369.72)))
            bunny = b;
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(39_993, bunny.guid); // Simon Game START timer
    p.waitUntil(() => p.sawCast(40_494), 2, "the game switched on");
    static immutable uint[4] push = [40_244, 40_245, 40_246, 40_247], introspection = [40_165, 40_055, 40_166, 40_167];
    p.waitUntil(() => p.sawCast(40_436), 10, "the player's turn (Level Start)");
    uint shown = 4;
    foreach (i, spell; push)
        if (p.sawCast(spell))
            shown = cast(uint) i;
    assert(shown < 4, "a colour shown");
    me.spells.castTriggeredAt(introspection[shown], me.state.guid);
    p.waitUntil(() => p.sawCast(40_063), 3, "a good press");
    p.waitUntil(() => p.sawCast(40_283), 3, "the level done (the clusters' END)");
    p.waitUntil(() => p.sawCast(40_387), 6, "the next level begins");
}

/// The Bloodmaul Brutebane Stout set down: the nearest ogre comes running, says so, and drinks (its EventAI told).
private void stout(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(2160, 6460, 42));
    Creature ogre;
    foreach (o; p.mobs(19_995))
        if (o.position.distanceSq(Position(2176.86, 6463.75, 42.29)) < 4)
            ogre = o;
    assert(ogre !is null, "the Bladespire Brute by the keg's place");
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(35_129, me.state.guid); // Bloodmaul Brutebane Stout
    p.waitUntil(() => p.mobs(21_241).length > 0, 2, "the stout's trigger");
    p.waitUntil(() => p.heard(18_170) || p.heard(18_171) || p.heard(18_172), 10, "an ogre's thirst");
    foreach (i; 0 .. p.players.length) // (out of the ogres' sight, the keg left)
        p.move(i, Position(2100, 6400 + i, 30));
    p.waitUntil(() => ogre.auras.find(35_240) !is null || p.mobs(21_241).length == 0, 40, "the ogre drinks");
    p.waitUntil(() => ogre.auras.find(35_240) !is null, 20, "Bloodmaul Intoxication");
}

void checkBem(WorldData d, ClientData c)
{
    soulgrinder(d, c);
    apexisRelic(d, c);
    stout(d, c);
}
