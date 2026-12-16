/// Grizzly Hills' camps: the Amberpine hunters, Blue Sky's wounded and Venture Bay's stragglers.
module dmangos.content.grizzlyhills_camps;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint haunch = 188_665, useStanding = 432; // the emote's ONESHOT_USESTANDING
    private enum float carcassReach = 4, woodsmanReach = 3;

    /// A stag lying beside a haunch was shot by the woodsmen: it only lies there.
    @creature("npc_wrath_tallhorn_stag")
    struct TallhornStag
    {
        enum Step : ubyte { lookForHaunch }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            steps.after(Step.lookForHaunch, 1.seconds); // once its cell has its objects
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.objectNearby(haunch, carcassReach))
                return;
            me.reactState(Reaction.passive);
            me.rooted(on: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.standState(StandState.dead);
        }
    }

    /// The woodsmen beside a carcass work on it.
    @creature("npc_wrath_amberpine_woodsman")
    struct AmberpineWoodsman
    {
        enum Step : ubyte { carve }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            steps.every(Step.carve, 3.seconds, 6.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.victim && me.objectNearby(haunch, woodsmanReach))
                me.emote(useStanding);
        }
    }

    private enum uint woundedCredit = 27_466; // both quests' objective

    /// What heals a wounded soldier, for which quest, and the thanks (broadcast texts).
    private struct Patient
    {
        uint entry, quest, remedy;
        uint[] thanks;
    }

    private static immutable Patient[] patients = [
        { 27_463, 12_288, 48_812, [26_656, 26_657, 26_659] },         // the Horde's skirmishers
        { 27_482, 12_296, 48_845, [26_682, 26_683, 26_684, 26_685] }, // Westfall's infantry
    ];

    /// Healed by a bandage or tourniquet, a wounded soldier stands up, gives thanks and walks off.
    @creature("npc_wrath_wounded_skirmisher", "npc_wrath_wounded_westfall_infantry")
    struct WoundedSoldier
    {
        private enum float walkAway = 12;
        enum Step : ubyte { leave }
        Schedule!Step steps;
        bool healed;

        void on(ref CreatureContext me, const ref Spawned e) { healed = false; }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (healed || !e.caster.isPlayer)
                return;
            foreach (const ref patient; patients)
            {
                if (patient.entry != me.self.entry || patient.remedy != e.spell
                        || me.questStatus(e.caster, patient.quest) != QuestProgress.incomplete)
                    continue;
                healed = true;
                me.groupKillCredit(e.caster, woundedCredit);
                me.reactState(Reaction.passive);
                me.unitFlags(UnitFlag.notAttackable);
                me.standState(StandState.stand);
                me.face(e.caster);
                me.sayText(patient.thanks[me.random(cast(uint) patient.thanks.length)], e.caster);
                steps.after(Step.leave, 2.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            import std.math : cos, sin;

            Location away = me.location;
            away.x -= walkAway * cos(away.orientation);
            away.y -= walkAway * sin(away.orientation);
            me.moveNow(away, 1, run: false);
            me.despawn(5_000);
        }
    }

    private enum uint smokeBomb = 49_075, chop = 43_410, stragglerCredit = 27_568;
    private enum uint smokeOutAlliance = 12_323, smokeOutHorde = 12_324;
    private enum Tag smokeComing = tag!"venture.smoke_coming"; // its value: the milliseconds until it lands
    private static immutable uint[] stragglerCries = [26_847, 26_848, 26_849, 26_850, 26_851];
    private static immutable Location gangway = Location(2717.0, -1986.0, 5.0); // toward the goblins' ship

    /// Smoked out of its hiding place, a straggler runs for the goblins' ship.
    @creature("npc_wrath_venture_co_straggler")
    struct VentureStraggler
    {
        static immutable Ability[] abilities = [
            { label: "chop", spell: chop, first: span(2000, 4000), every: span(10_000, 12_500) },
        ];
        Abilities!abilities casts;
        enum Step : ubyte { choke, run }
        Schedule!Step steps;
        EntityRef thrower;
        bool fleeing;

        void on(ref CreatureContext me, const ref Spawned e) { fleeing = false; }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == smokeComing && !fleeing)
            {
                thrower = e.from;
                steps.after(Step.choke, e.value.msecs);
            }
        }

        private void choke(ref CreatureContext me)
        {
            if (fleeing || (me.questStatus(thrower, smokeOutAlliance) != QuestProgress.incomplete
                    && me.questStatus(thrower, smokeOutHorde) != QuestProgress.incomplete))
                return;
            fleeing = true;
            me.groupKillCredit(thrower, stragglerCredit);
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            if (me.victim)
                me.evade();
            me.sayText(stragglerCries[me.random(cast(uint) stragglerCries.length)]);
            steps.after(Step.run, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.choke)
            {
                choke(me);
                return;
            }
            me.moveNow(gangway, 1);
            me.despawn(12_000);
        }
    }

    /// The bomb names its stragglers by the place it falls, which only its script sees; they hear of it as it lands.
    @spell("spell_wrath_venture_smoke_bomb") @spellIds(smokeBomb)
    struct VentureSmokeBomb
    {
        private enum uint straggler = 27_570;
        private enum float reach = 45, smokeRadius = 5, flightYardsPerSecond = 15; // the spell's range, radius, speed

        void on(ref SpellContext spell, const ref DestinationChosen e)
        {
            import std.math : sqrt;

            const flight = sqrt(spell.location(e.caster).distanceSq(e.at)) / flightYardsPerSecond;
            EntityRef[16] found;
            foreach (hidden; found[0 .. spell.creaturesNearby(e.caster, straggler, reach, found[])])
                if (spell.location(hidden).distanceSq(e.at) <= smokeRadius * smokeRadius)
                    spell.signal(hidden, smokeComing, cast(int)(flight * 1000) + 1);
        }
    }
}
