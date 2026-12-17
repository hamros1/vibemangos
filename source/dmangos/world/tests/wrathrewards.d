/// 3.3.5a's rewards by the world data: the reputation of Northrend's dungeons and the tabards that turn it to another
/// faction, and a jewelcrafter's perfect gems.
module dmangos.world.tests.wrathrewards;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields : PLAYER_FIELD_HONOR_CURRENCY;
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
