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

/// The longest fall counts, not their sum; bank slots, daily quests and a battleground's objectives count.
unittest
{
    if (!haveRealData())
        return;
    enum uint fell = 964, deposit = 546, fiveDailies = 973, defender = 200, flagReturned = 44;
    auto party = openPlain();
    auto mine = party.heroes[0].session.character.achievements;
    auto hero = party.hero;
    hero.countAchievement(CriteriaType.surviveFall, 0, 4000);
    hero.countAchievement(CriteriaType.surviveFall, 0, 4000);
    assert(!mine.has(fell), "two falls added up");
    hero.countAchievement(CriteriaType.surviveFall, 0, 6500);
    assert(mine.has(fell));
    hero.inventory.bankBagSlots = 7;
    party.run(6.seconds);
    assert(mine.has(deposit));
    foreach (_; 0 .. 5)
        hero.achievementDaily();
    assert(mine.has(fiveDailies) && !mine.has(31), "five in a day are not five days");
    hero.countAchievement(CriteriaType.battlegroundObjective, flagReturned, 50);
    assert(mine.has(defender));
}

/// "Quick Cap": the time runs from the flag taken up, not from the capture itself.
unittest
{
    if (!haveRealData())
        return;
    enum uint quickCap = 202, warsongFlagTaken = 61_266, warsongFlagCarried = 23_333, flagCaptured = 42;
    auto party = openPlain();
    auto mine = party.heroes[0].session.character.achievements;
    party.hero.countAchievement(CriteriaType.gainAura, warsongFlagCarried); // (its other half: the flag taken)
    party.hero.countAchievement(CriteriaType.battlegroundObjective, flagCaptured);
    assert(!mine.has(quickCap), "captured without its time");
    party.hero.markAchievement(AchievementMark.landed, warsongFlagTaken);
    party.run(80.seconds);
    party.hero.countAchievement(CriteriaType.battlegroundObjective, flagCaptured);
    assert(!mine.has(quickCap), "captured too late");
    party.hero.markAchievement(AchievementMark.landed, warsongFlagTaken);
    party.run(60.seconds);
    party.hero.countAchievement(CriteriaType.battlegroundObjective, flagCaptured);
    assert(mine.has(quickCap));
}

/// Luck of the Draw for who queued for a random dungeon, in it only; the strangers of its group are counted.
unittest
{
    import dmangos.world.social.dungeonfinder : luckOfTheDraw, spellLuckOfTheDraw;

    if (!haveRealData())
        return;
    enum uint utgardeKeep = 574, utgardeHeroic = 242 | 5 << 24, randomHeroic = 262;
    auto party = new Scene(utgardeKeep, Position(153.8, -86.5, 12.6), 2, classPaladin, 80);
    auto context = party.w.context;
    auto hero = party.hero;
    const friend = party.heroes[1].session.character.state.guid;
    auto group = context.groups.newGroup();
    assert(group.addLeaderInvite(hero.guid, hero.name));
    group.create();
    group.addMember(friend, "Herob");
    group.formedForDungeon(utgardeHeroic, [hero.guid: ubyte(2), friend: ubyte(8)], [hero.guid: randomHeroic]);
    foreach (member; party.heroes)
        luckOfTheDraw(member.session.character, group, context.clientData, context.worldData);
    assert(hero.auras.find(spellLuckOfTheDraw) !is null);
    assert(party.heroes[1].session.character.state.auras.find(spellLuckOfTheDraw) is null, "it chose its dungeon");
    assert(group.strangersTo(hero.guid) == 1);
    group.queuedIn = [hero.guid: 4, friend: 4];
    assert(group.strangersTo(hero.guid) == 0, "queued together");
    luckOfTheDraw(party.heroes[0].session.character, null, context.clientData, context.worldData);
    assert(hero.auras.find(spellLuckOfTheDraw) is null, "kept outside its dungeon");
}

/// A book counts as read by the client's report of it (it opens the pages itself), from near it only.
unittest
{
    import dmangos.protocol.packet : ClientGuid;

    if (!haveRealData())
        return;
    enum uint book = 175_738, criterion = 3762; // "Aegwynn and the Dragon Hunt", of "Well Read"
    auto party = openPlain();
    auto hero = party.hero;
    auto client = party.heroes[0];
    auto context = party.w.context;
    auto go = context.summonWildGameObject(client.session.character.map, book, hero.position, 60);
    assert(go !is null, "no book");
    client.write(Opcode.CMSG_GAMEOBJ_REPORT_USE, ClientGuid(go.guid));
    assert(client.session.character.achievements.progressOf(criterion) == 1, "reported, not counted");
}

/// A condition on a creature names its normal kind: it holds for the heroic copy's kind too, and not for another's.
unittest
{
    import dmangos.world.character.achievements : CriterionCondition;

    if (!haveRealData())
        return;
    enum uint utgardeKeep = 574, keleseth = 23_953, skarvald = 24_200, landed = 68_574, paletress = 12_307;
    auto party = new Scene(utgardeKeep, Position(153.8, -86.5, 12.6), [classPaladin], 80, dungeonDifficulty: 1);
    auto context = party.w.context;
    auto prince = party.summon(keleseth, party.hero.position), other = party.summon(skarvald, party.hero.position);
    assert(prince.template_.entry != keleseth, "a heroic copy has the normal kind");
    const before = context.worldData.criterionConditions.get(paletress, null);
    auto mine = party.heroes[0].session.character.achievements;
    (cast() context.worldData).criterionConditions[paletress] = [CriterionCondition(1, keleseth)];
    scope (exit)
        (cast() context.worldData).criterionConditions[paletress] = before.dup;
    party.hero.countAchievement(CriteriaType.beSpellTarget, landed, 1, CountedOn(party.map.unitOf(other)));
    assert(mine.progressOf(paletress) == 0, "another creature counted");
    party.hero.countAchievement(CriteriaType.beSpellTarget, landed, 1, CountedOn(party.map.unitOf(prince)));
    assert(mine.progressOf(paletress) == 1, "the heroic kind was not taken for its own");
}
