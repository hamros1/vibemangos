/// 3.3.5a's achievement criteria with a time, a start or a way to fail, and those counted together.
module dmangos.world.tests.wrathachievements;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import dmangos.scripting : seconds;
import dmangos.world.character.achievements : AchievementMark, CountedOn, CriteriaType;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571;

private Scene openPlain(size_t heroes = 1)
{
    return new Scene(northrend, Position(5792.4, -3015.4, 286.4), heroes, classPaladin, 80);
}

/// Ten firecrackers count only within thirty seconds of the first; what is late starts anew.
unittest
{
    if (!haveRealData())
        return;
    enum uint firecracker = 21_747, frenzied = 1552;
    auto party = openPlain();
    auto mine = party.heroes[0].session.character.achievements;
    party.hero.countAchievement(CriteriaType.useItem, firecracker, 9);
    party.run(31.seconds);
    party.hero.countAchievement(CriteriaType.useItem, firecracker);
    assert(!mine.has(frenzied), "counted past its time");
    party.hero.countAchievement(CriteriaType.useItem, firecracker, 8);
    party.run(20.seconds);
    assert(!mine.has(frenzied));
    party.hero.countAchievement(CriteriaType.useItem, firecracker);
    assert(mine.has(frenzied), "ten in time, not earned");
}

/// A time an event starts: nothing counts before it or after it runs out; the event again starts a fight's time anew.
unittest
{
    if (!haveRealData())
        return;
    enum uint warsong = 489, warsongStart = 8563, expedience = 201;
    auto party = openPlain(2);
    auto mine = party.heroes[0].session.character.achievements;
    auto hero = party.hero;
    hero.countAchievement(CriteriaType.winBattleground, warsong);
    assert(!mine.has(expedience), "won without its start");
    hero.markAchievement(AchievementMark.event, warsongStart);
    party.run(421.seconds);
    hero.countAchievement(CriteriaType.winBattleground, warsong);
    assert(!mine.has(expedience), "won too late");
    hero.markAchievement(AchievementMark.event, warsongStart);
    party.run(300.seconds);
    hero.markAchievement(AchievementMark.event, warsongStart);
    party.run(300.seconds);
    hero.countAchievement(CriteriaType.winBattleground, warsong);
    assert(mine.has(expedience), "won in time, not earned");
    assert(!party.heroes[1].session.character.achievements.has(expedience));
}

/// Emblems of any kind count together.
unittest
{
    if (!haveRealData())
        return;
    enum uint heroism = 40_752, valor = 40_753, twentyFive = 3839;
    auto party = openPlain();
    auto mine = party.heroes[0].session.character.achievements;
    party.hero.countAchievement(CriteriaType.lootItem, heroism, 20);
    party.run(1.seconds);
    assert(!mine.has(twentyFive));
    party.hero.countAchievement(CriteriaType.lootItem, valor, 5);
    party.run(1.seconds);
    assert(mine.has(twentyFive), "the kinds were not added up");
}
