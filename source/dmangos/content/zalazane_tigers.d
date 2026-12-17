/// Lady Of Da Tigers (25470), of Zalazane's Fall: the tiger matriarch comes for whoever rides a Spirit of the Tiger to
/// her place, and Zen'tabra ends the fight.
module dmangos.content.zalazane_tigers;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;

    private enum uint spirit = 40_305; // the player's tiger
    private enum uint noSummon = 75_213, detect = 75_180, riderSpirit = 75_166, zentabraTrigger = 75_212;

    private EntityRef riderOf(ref CreatureContext me, EntityRef tiger)
    {
        const rider = me.passengerIn(tiger, 0);
        return rider.isPlayer ? rider : me.ownerOf(tiger);
    }

    @creature("npc_wrath_tiger_matriarch_credit")
    struct MatriarchsPlace
    {
        private enum uint summonMatriarch = 75_187, appears = 40_335; // The tiger matriarch appears!
        enum Step : ubyte { look }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.every(Step.look, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[10] tigers;
            foreach (tiger; tigers[0 .. me.creaturesNearby(spirit, 15, tigers[])])
            {
                const rider = riderOf(me, tiger);
                if (!rider.isPlayer || me.hasAura(rider, noSummon) || me.hasAura(rider, zentabraTrigger))
                    continue;
                me.castAs(rider, noSummon, rider, triggered: true);
                me.castAs(rider, detect, rider, triggered: true);
                me.castAs(rider, summonMatriarch, rider, triggered: true);
                me.sayText(appears, rider);
            }
        }
    }

    @creature("npc_wrath_tiger_matriarch")
    struct TigerMatriarch
    {
        private enum uint viciousBite = 75_164, summonZentabra = 75_181, ejectPassengers = 50_630;
        static immutable Ability[] abilities = [
            { label: "pounce", spell: 61_184, first: span(100), every: span(30_000) },
        ];
        Abilities!abilities casts;
        private EntityRef tiger;
        private bool beaten;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(viciousBite, triggered: true);
            tiger = me.creatureNearby(spirit, 40);
            if (!tiger)
                return;
            me.attack(tiger);
            me.addThreat(tiger, 500_000);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (beaten || !e.crossed(20) || e.attacker.entry != spirit)
                return;
            beaten = true;
            me.unitFlags(UnitFlag.notAttackable);
            const rider = riderOf(me, e.attacker);
            me.castAs(rider, zentabraTrigger, rider, triggered: true);
            me.castAs(rider, summonZentabra, rider, triggered: true);
            me.castAs(e.attacker, ejectPassengers, e.attacker, triggered: true);
            letGo(me, rider);
            me.despawn(500);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim != tiger)
                return;
            letGo(me, me.ownerOf(tiger));
            me.despawn();
        }

        private void letGo(ref CreatureContext me, EntityRef rider)
        {
            foreach (aura; [noSummon, detect, riderSpirit, zentabraTrigger])
                me.removeAura(rider, aura);
        }
    }
}
