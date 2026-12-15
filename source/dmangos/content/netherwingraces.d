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
    Race(23340, 11064, 4, 7, 9, 35, 37, 21362, 21363, 40847, 40850),
    Race(23342, 11067, 5, 7, 9, 53, 60, 21418, 21419, 40984, 40986, 40909, 23357),
    Race(23344, 11068, 6, 9, 12, 79, 90, 21421, 21422, 40992, 40994, 40894, 23358),
    Race(23345, 11069, 4, 4, 12, 107, 111, 21423, 21424, 41006, 41008, 40928, 23359),
    Race(23346, 11070, 5, 9, 12, 166, 172, 21425, 21426, 41014, 41016, 40930, 23360),
    Race(23348, 11071, 3, 7, 10, 140, 145, 21430, 21431, 41020, 41023, 40945, 23361),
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
            if (race.quest == 11071)
                me.sayText(21432, challenger);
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
            const radius = race.quest == 11071 ? 5 : 10;
            launchHazard(me, race, at, radius);
        }
        if (race.quest < 11070 && me.locationOf(me.self, at))
            launchHazard(me, race, at, 15);
        const delay = race.quest == 11071 ? 1 + me.random(2) : race.quest == 11070 ? 1 + me.random(4) : 4;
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
