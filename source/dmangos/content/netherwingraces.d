/// Netherwing Ledge's six Dragonmaw races. The imported script waypoints provide the flight routes.
module dmangos.content.netherwingraces;

import dmangos.scripting;

private struct Race
{
    uint entry, quest;
    uint takeoff, start, hazards, finish, home;
    uint challenge, victory;
    uint check, burst, attack, marker;
}

private immutable Race[] races = [
    Race(23_340, 11_064, 4, 7, 9, 35, 37, 21_362, 21_363, 40_847, 40_850),
    Race(23_342, 11_067, 5, 7, 9, 53, 60, 21_418, 21_419, 40_984, 40_986, 40_909, 23_357),
    Race(23_344, 11_068, 6, 9, 12, 79, 90, 21_421, 21_422, 40_992, 40_994, 40_894, 23_358),
    Race(23_345, 11_069, 4, 4, 12, 107, 111, 21_423, 21_424, 41_006, 41_008, 40_928, 23_359),
    Race(23_346, 11_070, 5, 9, 12, 166, 172, 21_425, 21_426, 41_014, 41_016, 40_930, 23_360),
    Race(23_348, 11_071, 3, 7, 10, 140, 145, 21_430, 21_431, 41_020, 41_023, 40_945, 23_361),
];

@creature("npc_dragonmaw_racer_muckjaw", "npc_dragonmaw_racer_trope", "npc_dragonmaw_racer_corlok",
    "npc_dragonmaw_racer_ichman", "npc_dragonmaw_racer_mulverick", "npc_dragonmaw_racer_skyshatter")
struct DragonmawRacer
{
    // own timers: check the rider's distance and launch hazards only during the corresponding legs.
    enum Step : ubyte { check, attack }
    Schedule!Step steps;
    EntityRef challenger;
    uint raceIndex;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        foreach (i, ref race; races)
        {
            if (race.entry != me.entryOf(me.self) || race.quest != e.quest)
                continue;
            if (challenger)
            {
                me.failQuest(e.player, race.quest);
                return;
            }
            raceIndex = cast(uint) i;
            challenger = e.player;
            me.sayText(race.challenge, challenger);
            me.npcFlags(0);
            me.walkScriptPath(0, run: true);
            return;
        }
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (!challenger || e.path != 0)
            return;
        const ref race = races[raceIndex];
        if (e.point == race.takeoff)
            me.flying(on: true);
        if (e.point == race.start)
        {
            if (race.quest == 11_071)
                me.sayText(21_432, challenger);
            me.castSelf(race.check, triggered: true);
            steps.every(Step.check, 1.seconds);
        }
        if (e.point == race.hazards)
        {
            me.castSelf(race.burst, triggered: true);
            if (race.attack)
                steps.after(Step.attack, (1 + me.random(3)).seconds);
        }
        if (e.point == race.finish)
        {
            if (keptUp(me, race))
            {
                me.sayText(race.victory, challenger);
                me.questEvent(challenger, race.quest);
                clearHazards(me, race);
            }
            else
                reset(me, race);
        }
        if (e.point == race.home && challenger)
            reset(me, race);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!challenger)
            return;
        const ref race = races[raceIndex];
        if (!keptUp(me, race))
        {
            reset(me, race);
            return;
        }
        if (step != Step.attack)
            return;
        Location at;
        if (me.locationOf(challenger, at))
        {
            const radius = race.quest == 11_071 ? 5 : 10;
            launchHazard(me, race, at, radius);
        }
        if (race.quest < 11_070 && me.locationOf(me.self, at))
            launchHazard(me, race, at, 15);
        const delay = race.quest == 11_071 ? 1 + me.random(2) : race.quest == 11_070 ? 1 + me.random(4) : 4;
        steps.after(Step.attack, delay.seconds);
    }

    private bool keptUp(ref CreatureContext me, const ref Race race)
    {
        return me.questStatus(challenger, race.quest) == QuestProgress.incomplete
            && me.alive(challenger) && me.distanceTo(challenger) <= 100;
    }

    private void launchHazard(ref CreatureContext me, const ref Race race, Location at, int radius)
    {
        at.x += cast(int) me.random(radius * 2 + 1) - radius;
        at.y += cast(int) me.random(radius * 2 + 1) - radius;
        if (const marker = me.summon(race.marker, at, 6000))
            me.castSpell(race.attack, marker, triggered: true);
    }

    private void clearHazards(ref CreatureContext me, const ref Race race)
    {
        steps.clear();
        me.removeAura(me.self, race.check);
        me.removeAura(me.self, race.burst);
        me.flying(on: false);
    }

    private void reset(ref CreatureContext me, const ref Race race)
    {
        if (me.questStatus(challenger, race.quest) == QuestProgress.incomplete)
            me.failQuest(challenger, race.quest);
        challenger = EntityRef.init;
        clearHazards(me, race);
        me.restoreNpcFlags();
        me.sendHome();
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (challenger)
            reset(me, races[raceIndex]);
    }
}
