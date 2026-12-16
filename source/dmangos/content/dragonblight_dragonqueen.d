/// The Dragon Queen: Children's Week's Northrend orphans brought before Alexstrasza at Wyrmrest Temple.
module dmangos.content.dragonblight_dragonqueen;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum float audienceRange = 10, courtRange = 40;
    private enum uint queen = 26_917, krasus = 27_990;

    private struct Line
    {
        uint text;
        uint by; /// who says it (none: the orphan)
    }

    /// An orphan, the quest that brings it here, and what they say (broadcast texts).
    private struct Visit
    {
        uint orphan, quest;
        Line[] lines;
    }

    private static immutable Visit[] visits = [
        { 33_533, 13_954, [{ 34_631 }, { 34_632 }, { 34_633 }, { 34_634 }, { 34_635, queen }] }, // Roo
        { 33_532, 13_955, [{ 34_655 }, { 34_665, krasus }, { 34_664 }, { 34_635, queen }, { 34_666 }] },
    ];

    @creature("boss_wrath_alexstrasza_the_life_binder")
    struct AlexstraszaAudience
    {
        enum Step : ubyte { look, speak }
        Schedule!Step steps;
        EntityRef orphan, guardian;
        ubyte visit, line;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.look, 2.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.speak)
                speak(me);
            else if (!orphan)
                look(me);
        }

        private void look(ref CreatureContext me)
        {
            EntityRef[8] found;
            foreach (index, const ref each; visits)
                foreach (child; found[0 .. me.creaturesNearby(each.orphan, audienceRange, found[])])
                {
                    const owner = me.ownerOf(child);
                    if (!owner.isPlayer || me.questStatus(owner, each.quest) != QuestProgress.incomplete)
                        continue;
                    orphan = child;
                    guardian = owner;
                    visit = cast(ubyte) index;
                    line = 0;
                    steps.after(Step.speak, 1.seconds);
                    return;
                }
        }

        private void speak(ref CreatureContext me)
        {
            const lines = visits[visit].lines;
            if (!me.alive(orphan) || me.questStatus(guardian, visits[visit].quest) != QuestProgress.incomplete)
            {
                orphan = guardian = EntityRef.init;
                return;
            }
            if (line < lines.length)
            {
                const by = lines[line].by;
                if (by == queen)
                    me.sayText(lines[line].text, orphan);
                else if (const speaker = by ? me.creatureNearby(by, courtRange) : orphan)
                    me.sayAs(speaker, lines[line].text, guardian);
                line++;
                steps.after(Step.speak, 5.seconds);
                return;
            }
            me.questEvent(guardian, visits[visit].quest);
            orphan = guardian = EntityRef.init;
        }
    }
}
