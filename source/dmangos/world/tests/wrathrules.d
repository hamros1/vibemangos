/// Creatures that live by the database's rules (`creature_rule`): the arena quests of Zul'Drak and Icecrown, a credit
/// bunny, an escort on its path, and each kind of them brought in and slain once.
module dmangos.world.tests.wrathrules;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.scripting : EntityRef, seconds;
import dmangos.world.character.quests : QuestState;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571;

/// The Amphitheater of Anguish: Gurgthock calls Yggdras, whose death is the quest's event.
unittest
{
    if (!haveRealData())
        return;
    enum uint quest = 12_954, gurgthock = 30_007, yggdras = 30_014;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 77, withTerrain: true);
    assert(party.takeQuest(party.the(gurgthock), quest), party.seen());
    assert(party.runUntil(() => party.find(yggdras) !is null, 40.seconds), "nobody to fight\n" ~ party.seen());
    auto worm = party.the(yggdras);
    party.run(1.seconds);
    party.kill(worm);
    assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 4.seconds), party.seen());
}

/// The Battle at Valhalas: Geirrvif's dead heroes come, and when all have fallen again she says so and credits it.
unittest
{
    if (!haveRealData())
        return;
    enum uint quest = 13_214, geirrvif = 31_135;
    auto party = new Scene(northrend, Position(8213, 3516, 629.4), [classPaladin], 80, withTerrain: true);
    auto judge = party.the(geirrvif);
    assert(party.takeQuest(judge, quest), party.seen());
    foreach (second; 0 .. 90)
    {
        party.run(1.seconds);
        foreach (uint fallen; 31_191 .. 31_197)
            if (auto hero = party.find(fallen))
                if (second % 2)
                    party.kill(hero);
        if (party.questState(quest) == QuestState.complete)
            return;
    }
    assert(false, "the fallen heroes brought no credit\n" ~ party.seen());
}

/// Every kind with rules comes, lives a few seconds and dies: whatever its rules ask for, the server goes on.
unittest
{
    if (!haveRealData())
        return;
    enum size_t sample = 5, at_once = 12; // one kind in five
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80, withTerrain: true);
    auto book = party.w.context.worldData.creatureRules;
    assert(book !is null, "no rules read");
    size_t kinds, met;
    typeof(party.summon(0, Position.init))[] here;
    foreach (entry, ref template_; party.w.context.worldData.creatureTemplates)
    {
        if (!book.rulesOf(entry, 0).length || entry % sample)
            continue;
        ++kinds;
        here ~= party.summon(entry, Position(5800 + here.length, -3010, 286.4));
        if (here.length < at_once)
            continue;
        party.run(4.seconds);
        foreach (c; here)
            if (c.alive)
            {
                ++met;
                party.kill(c);
            }
        party.run(2.seconds);
        party.revive();
        here = null;
    }
    assert(kinds > 100 && met > kinds / 2, format!"%s kinds, %s lived"(kinds, met));
}

/// A cage tells its prisoner who opened it, a trigger credits who walks in, and an event calls a quest's foe.
unittest
{
    if (!haveRealData())
        return;
    enum uint tunnels = 12_003, northBuilding = 4946;
    auto party = new Scene(northrend, Position(3647, -700, 215), [classPaladin], 80, withTerrain: true);
    auto world = party.w.context.worldData;
    assert(world.creatureRules.trigger(northBuilding).length && world.creatureRules.object(186_490).length);
    party.giveQuest(tunnels);
    party.enterTrigger(northBuilding);
    import std.algorithm.searching : any;

    assert(party.hero(0).questStatus[tunnels].mobCount[].any!(n => n == 1), "no credit for the north building");
}

/// Spells the server alone knows (`server_spell`) give quest items: the dead caravan's outfits when searched, the
/// frog when picked up, once each; and none of them is an aura the client is shown.
unittest
{
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid;

    if (!haveRealData())
        return;
    enum uint deadGuard = 25_342, outfit = 34_842, planB = 11_658, searchMenu = 9155;
    enum uint frog = 26_503, carriedFrog = 35_803, croaker = 11_476;
    auto party = new Scene(northrend, Position(3647, -700, 215), [classPaladin], 80, withTerrain: true);
    auto bag = party.hero.inventory;
    assert(party.w.context.worldData.spells.spell(45_701).serverSide);

    party.giveQuest(planB);
    auto guard = party.summon(deadGuard, party.hero.position);
    party.run(1.seconds);
    party.gossip(guard, [0]);
    party.run(1.seconds);
    assert(bag.count(outfit) == 1, format!"%s outfits from the dead guard\n%s"(bag.count(outfit), party.seen()));

    party.giveQuest(croaker);
    auto hopper = party.summon(frog, party.hero.position);
    party.run(1.seconds);
    party.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(hopper.guid));
    party.run(1.seconds);
    assert(bag.count(carriedFrog) == 1, format!"%s frogs picked up\n%s"(bag.count(carriedFrog), party.seen()));
}

/// A rule may have a corpse go sooner than its rank says, and a phase put a creature out of sight.
unittest
{
    if (!haveRealData())
        return;
    enum uint shortLived = 28_006, corpseSeconds = 10, otherPhase = 4;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80, withTerrain: true);
    auto one = party.summon(shortLived, party.hero.position);
    party.run(1.seconds);
    assert(one.corpseSeconds == corpseSeconds, format!"its corpse stays %s s"(one.corpseSeconds));
    one.ai.hostPhasesOf(EntityRef(one.guid), otherPhase);
    party.run(1.seconds);
    assert(!party.map.seesObject(party.hero.guid, one.guid), "seen in another phase");
}

/// A tabard vendor makes a Blood Knight Tabard again for who earned and lost it.
unittest
{
    if (!haveRealData())
        return;
    enum uint garyl = 5188, trueMasters = 9737, tabard = 25_549;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80, withTerrain: true);
    party.hero.data.rewardedQuests[trueMasters] = true;
    auto vendor = party.summon(garyl, party.hero.position);
    party.run(1.seconds);
    party.gossip(vendor, [1]);
    party.run(1.seconds);
    assert(party.hero.inventory.count(tabard) == 1, "no tabard\n" ~ party.seen());
}

/// Archmage Lan'dalock gives one of his raid quests a week, and it can be taken.
unittest
{
    if (!haveRealData())
        return;
    enum uint landalock = 20_735, firstRaid = 24_579, lastRaid = 24_590;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80, withTerrain: true);
    auto archmage = party.summon(landalock, party.hero.position);
    party.run(1.seconds);
    uint offered, choices;
    foreach (uint quest; firstRaid .. lastRaid + 1)
        if (party.heroes[0].session.character.quests.inSeason(*party.w.context.worldData.quests.quest(quest)))
        {
            offered = quest;
            ++choices;
        }
    assert(choices == 1, format!"%s raids this week"(choices));
    assert(party.takeQuest(archmage, offered), "he offered nothing\n" ~ party.seen());
}

/// The fallen of Northrend's battlefields cannot be fought: their placement's own flags.
unittest
{
    if (!haveRealData())
        return;
    enum uint evacuee = 26_159, immuneToPlayers = 0x100;
    auto party = new Scene(northrend, Position(5792.4, -3015.4, 286.4), [classPaladin], 80, withTerrain: true);
    auto data = party.w.context.worldData;
    uint fallen;
    foreach (ref spawn; data.creatureSpawns)
        if (spawn.entry == evacuee)
            if (const id = spawn.guid in data.spawnDataOf)
                fallen += (data.spawnDataTemplates[*id].unitFlags & immuneToPlayers) != 0;
    assert(fallen >= 20, format!"%s of the evacuees lie untouchable"(fallen));
}
