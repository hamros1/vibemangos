/// The Death Knight's prison duel and the Chapter II prisoner scene on their native map.
module dmangos.world.tests.wrathacherus;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene;
    import std.algorithm.searching : find;

    enum ubyte deathKnight = 6;
    enum uint ebonHold = 609;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_848, door = 191_586, initiate = 29_519, icyTouch = 52_372;
        auto pupil = new Scene(ebonHold, Position(2450.92, -5615.87, 417.27), [deathKnight], 55, withTerrain: true);
        auto cell = pupil.objects(door);
        assert(cell.length == 1);
        pupil.use(cell[0]);
        assert(!pupil.doorOpen(door), "the Soul Prison opened without its quest");
        pupil.giveQuest(quest);
        pupil.use(cell[0]);
        assert(pupil.doorOpen(door), "the Soul Prison stayed closed");
        const cellExit = Position(2453.18, -5611.39, 415.21);
        auto inmates = pupil.all(initiate).find!(c => Scene.distance(c.position, cellExit) < 1);
        assert(inmates.length);
        auto captive = inmates[0];
        pupil.moveHero(0, captive.position);
        assert(pupil.runUntil(() => captive.ai.inCombat && pupil.cast_(icyTouch, captive.guid), 18.seconds),
            pupil.seen());
        pupil.kill(captive);
        assert(pupil.runUntil(() => pupil.questState(quest) == QuestState.complete, 2.seconds), pupil.seen());
        assert(pupil.runUntil(() => !pupil.doorOpen(door), 20.seconds), "the cell did not close again");
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_742, ellen = 29_061, chapterTwo = 52_597;
        auto pupil = new Scene(ebonHold, Position(1324.04, -5740.96, 137.55), [deathKnight], 55, withTerrain: true);
        pupil.castTriggered(0, chapterTwo, pupil.hero.guid);
        assert(pupil.hero.phaseMask & 4);
        pupil.run(2.seconds);
        auto prisoner = pupil.the(ellen);
        assert(prisoner.values.unitFlags & UnitFlags.immuneToPlayer, "the prisoner is attackable before the scene");
        pupil.giveQuest(quest);
        pupil.moveHero(0, prisoner.position);
        assert(pupil.runUntil(() => !(prisoner.values.unitFlags & UnitFlags.immuneToPlayer), 27.seconds), pupil.seen());
        pupil.kill(prisoner);
        assert(pupil.runUntil(() => pupil.questState(quest) == QuestState.complete, 2.seconds), pupil.seen());
    }
}
