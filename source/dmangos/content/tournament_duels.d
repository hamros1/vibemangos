/**
 * The Argent Tournament's mounted duels: the cities' valiants (The Grand Melee) and champions (Among the Champions),
 * and the Argent Crusade's riders the squires call (The Aspirant's Challenge, The Valiant's Challenge). Who may
 * challenge, the opening, the intervals and the lines are TrinityCore 3.3.5's data.
 */
module dmangos.content.tournament_duels;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint lanceEquipped = 62_853, onTournamentMount = 63_034;
    private enum uint defend = 62_719, keepsDefending = 64_223, charge = 63_010, thrust = 62_544;
    private enum uint shieldBreaker = 62_575, shieldImpact = 62_626, chargeImpact = 62_874;
    private enum uint friendly = 35, argentChampion = 33_707, argentValiant = 33_448;
    private enum uint rangedTarget = 33_243, chargeTarget = 33_272; // the practice targets count their own layers

    private enum Rank : ubyte { valiant, champion }

    private struct Duelist
    {
        uint entry;
        Rank rank;
        uint bested;        // the aura of who beat this city's rider today
        uint bestedTrigger; // the spell that gives it
    }

    private static immutable Duelist[20] duelists = [
        Duelist(33_559, Rank.valiant, 64_805, 64_831), Duelist(33_562, Rank.valiant, 64_808, 64_838),
        Duelist(33_558, Rank.valiant, 64_809, 64_830), Duelist(33_564, Rank.valiant, 64_810, 64_832),
        Duelist(33_306, Rank.valiant, 64_811, 64_833), Duelist(33_285, Rank.valiant, 64_812, 64_834),
        Duelist(33_382, Rank.valiant, 64_813, 64_835), Duelist(33_561, Rank.valiant, 64_814, 64_836),
        Duelist(33_383, Rank.valiant, 64_815, 64_837), Duelist(33_384, Rank.valiant, 64_816, 64_839),
        Duelist(33_738, Rank.champion, 64_805, 64_831), Duelist(33_739, Rank.champion, 64_808, 64_838),
        Duelist(33_740, Rank.champion, 64_809, 64_830), Duelist(33_743, Rank.champion, 64_810, 64_832),
        Duelist(33_744, Rank.champion, 64_811, 64_833), Duelist(33_745, Rank.champion, 64_812, 64_834),
        Duelist(33_746, Rank.champion, 64_813, 64_835), Duelist(33_747, Rank.champion, 64_814, 64_836),
        Duelist(33_748, Rank.champion, 64_815, 64_837), Duelist(33_749, Rank.champion, 64_816, 64_839),
    ];

    private static immutable uint[10] grandMelee = [13_665, 13_745, 13_750, 13_756, 13_761, 13_767, 13_772, 13_777,
        13_782, 13_787];
    private static immutable uint[4] amongTheChampions = [13_790, 13_793, 13_811, 13_814];
    private static immutable uint[10] valiantsChallenge = [13_699, 13_713, 13_723, 13_724, 13_725, 13_726, 13_727,
        13_728, 13_729, 13_731];
    private static immutable uint[2] aspirantsChallenge = [13_679, 13_680];

    private bool underWay(ref CreatureContext me, EntityRef player, const uint[] quests)
    {
        foreach (quest; quests)
            if (me.questStatus(player, quest) == QuestProgress.incomplete)
                return true;
        return false;
    }

    private bool mounted(ref CreatureContext me, EntityRef player)
    {
        return me.hasAura(player, onTournamentMount) && me.vehicleOf(player);
    }

    /// A rider's fight: its blows, its shield, and the room it makes to charge again.
    private mixin template Joust()
    {
        static immutable Ability[] abilities = [
            { label: "thrust", spell: thrust, first: span(1500), every: span(1500, 4000) },
            { label: "breaker", spell: shieldBreaker, when: enemiesBeyond(5), first: span(4000),
                every: span(4000, 7000) },
            { label: "charge", spell: charge, when: enemiesBeyond(8), first: span(3000), every: span(3000) },
        ];
        Abilities!abilities blows;

        enum Step : ubyte { begin, charge, rideOff }
        Schedule!Step timers;
        EntityRef foe;
        bool over;

        private enum uint ahead = 1;
        private enum uint layers = 3;

        // It raises its shield and takes up its place; the duel begins when it is ready.
        private void prepare(ref CreatureContext me, EntityRef player)
        {
            foe = player;
            over = false;
            me.deathPrevention(on: true);
            foreach (layer; 0 .. layers)
                me.castSelf(defend, triggered: true);
            me.castSelf(keepsDefending, triggered: true);
        }

        private void rideAhead(ref CreatureContext me, float yards)
        {
            import std.math : cos, sin;

            Location at = me.location;
            at.x += yards * cos(at.orientation);
            at.y += yards * sin(at.orientation);
            me.moveNow(at, ahead);
        }

        private void begin(ref CreatureContext me)
        {
            enum uint hostile = 14;
            static immutable uint[4] challenges = [33_755, 33_756, 33_757, 33_758];

            if (!me.alive(foe) || !mounted(me, foe))
                return leave(me);
            me.setFaction(hostile);
            me.sayText(challenges[me.random(challenges.length)], foe);
            me.combatMovement(on: false); // (it stands to charge)
            me.attack(me.vehicleOf(foe));
            timers.after(Step.charge, 1500.msecs);
            timers.after(Step.rideOff, 9.seconds);
        }

        // Its foe off his mount has lost (an estimate: TrinityCore's fight him on foot until he dies).
        private void fightOn(ref CreatureContext me, Step step)
        {
            enum float room = 15; // (TrinityCore's 12 fall short of the charge's eight yards: an estimate)

            if (!me.alive(foe) || !mounted(me, foe))
                return won(me);
            if (step == Step.charge)
                return chargeBack(me);
            me.combatMovement(on: false);
            rideAhead(me, room);
            timers.after(Step.rideOff, (9000 + me.random(1000)).msecs);
        }

        // It stands off its foe: it charges from there, and closes in.
        private void chargeBack(ref CreatureContext me)
        {
            me.castSpell(charge, me.vehicleOf(foe));
            me.combatMovement(on: true);
        }

        private void won(ref CreatureContext me)
        {
            static immutable uint[4] boasts = [33_777, 33_764, 33_779, 33_778];

            if (over)
                return;
            over = true;
            me.sayText(boasts[me.random(boasts.length)]);
            leave(me);
        }

        // Whether this blow has beaten it: it gives in.
        private bool yields(ref CreatureContext me, const ref Damaged e, uint percent)
        {
            static immutable uint[4] surrenders = [33_774, 33_776, 33_775, 33_760];

            if (over || !foe || !me.inCombat || e.after > percent)
                return false;
            over = true;
            me.sayText(surrenders[me.random(surrenders.length)]);
            return true;
        }

        private void leave(ref CreatureContext me)
        {
            timers.clear();
            me.combatMovement(on: true);
            me.setFaction(friendly);
            me.removeAura(me.self, keepsDefending);
            me.removeAura(me.self, defend);
            foe = EntityRef.init;
            if (me.inCombat)
                me.evade();
        }
    }

    /// A city's valiant or champion, beside the lists.
    @creature("npc_wrath_tournament_duelist")
    struct TournamentDuelist
    {
        mixin Joust;

        private enum string ready = "I am ready to fight!";
        private enum uint readyAction = 1;
        private enum uint bestedValiant = 63_060, bestedChampion = 63_597;

        private const(Duelist)* mine(ref CreatureContext me)
        {
            foreach (ref one; duelists)
                if (one.entry == me.self.entry)
                    return &one;
            return null;
        }

        private bool mayFight(ref CreatureContext me, EntityRef player, const Duelist* who)
        {
            return !foe && mounted(me, player) && me.hasAura(player, lanceEquipped) && !me.hasAura(player, who.bested)
                && underWay(me, player, who.rank == Rank.valiant ? grandMelee[] : amongTheChampions[]);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            enum uint sureValiant = 14_384, sureChampion = 14_421, beaten = 14_489;

            const who = mine(me);
            if (who is null)
                return;
            me.consume();
            GossipMenu menu;
            if (me.hasAura(e.player, who.bested))
                return me.sendGossip(e.player, beaten, menu);
            if (mayFight(me, e.player, who))
                menu.add(GossipIcon.chat, ready, readyAction);
            me.sendGossip(e.player, who.rank == Rank.valiant ? sureValiant : sureChampion, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            enum float toTheLists = 20;

            const who = mine(me);
            if (who is null || e.action != readyAction)
                return;
            me.consume();
            me.closeGossip(e.player);
            if (!mayFight(me, e.player, who))
                return;
            prepare(me, e.player);
            rideAhead(me, toTheLists);
            timers.after(Step.begin, 3500.msecs);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == ahead && me.inCombat)
                chargeBack(me);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            const who = mine(me);
            if (who is null || !yields(me, e, who.rank == Rank.valiant ? 3 : 6))
                return;
            me.castAs(foe, who.rank == Rank.valiant ? bestedValiant : bestedChampion, foe, triggered: true);
            me.castAs(foe, who.bestedTrigger, foe, triggered: true);
            leave(me);
        }

        void on(ref CreatureContext me, const ref KilledUnit e) { won(me); }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (foe)
                leave(me);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.begin)
                begin(me);
            else
                fightOn(me, step);
        }
    }

    /// The Argent Crusade's rider a squire called for his challenger: it rides into the ring and fights him there.
    @creature("npc_wrath_argent_valiant")
    struct ArgentRider
    {
        mixin Joust;

        private enum uint ring = 2;
        private enum uint bestedArgentValiant = 63_049, bestedArgentChampion = 63_516;
        private static immutable Location aspirants = Location(8599.258, 963.951, 547.553);
        private static immutable Location valiants = Location(8562.08, 1115.05, 556.787);

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (!me.owner.isPlayer)
                return;
            me.setFaction(friendly);
            prepare(me, me.owner);
            me.moveNow(me.self.entry == argentChampion ? valiants : aspirants, ring);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == ring && foe)
                timers.after(Step.begin, 1.seconds);
            else if (e.point == ahead && me.inCombat)
                chargeBack(me);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!yields(me, e, percent: 6))
                return;
            me.castAs(foe, me.self.entry == argentChampion ? bestedArgentChampion : bestedArgentValiant, foe,
                triggered: true);
            leave(me);
        }

        void on(ref CreatureContext me, const ref KilledUnit e) { won(me); }

        void on(ref CreatureContext me, const ref Reset e)
        {
            me.setFaction(friendly);
            if (over)
                me.despawn(3000);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step != Step.begin)
                return fightOn(me, step);
            begin(me);
            if (!foe)
                me.despawn(3000);
        }
    }

    /// Squire David and Squire Danny: "I am ready to fight!"
    @creature("npc_wrath_tournament_squire")
    struct TournamentSquire
    {
        private enum uint davidsMenu = 10_340, dannysMenu = 10_343, ready = 0;
        private enum uint callValiant = 63_028, callChampion = 63_171;

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            enum float ring = 100;
            const danny = e.menu == dannysMenu;
            if ((!danny && e.menu != davidsMenu) || e.option != ready)
                return;
            me.consume();
            me.closeGossip(e.player);
            const rider = danny ? argentChampion : argentValiant;
            if (mounted(me, e.player) && underWay(me, e.player, danny ? valiantsChallenge[] : aspirantsChallenge[])
                    && !me.creatureNearby(rider, ring))
                me.castSpell(danny ? callChampion : callValiant, e.player, triggered: true);
        }
    }

    /// "Bested": the winner's mark, or his aura for the day.
    @spell("spell_wrath_tournament_bested")
    @spellIds(63_060, 63_061, 63_062, 63_597, 64_830, 64_831, 64_832, 64_833, 64_834, 64_835, 64_836, 64_837, 64_838,
        64_839)
    struct TournamentBested
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const rider = e.target.isPlayer ? e.target : spell.passengerIn(e.target, 0);
            if (rider.isPlayer && e.value > 0)
                spell.castSpell(rider, e.value, rider);
        }
    }

    /// Shield-Breaker and Charge take a layer of Defend from whom they strike, his rider's shield showing it too.
    @spell("spell_wrath_tournament_breaks_defend") @spellIds(shieldImpact, chargeImpact, charge)
    struct BreaksDefend
    {
        private static immutable uint[2] defends = [defend, 66_482];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.target.entry == rangedTarget || e.target.entry == chargeTarget)
                return;
            spell.consume();
            const rider = e.target.isPlayer ? EntityRef.init : spell.passengerIn(e.target, 0);
            foreach (shield; defends)
            {
                const stacks = spell.auraStacks(e.target, shield);
                if (!stacks)
                    continue;
                spell.setAuraStacks(e.target, shield, stacks - 1);
                if (rider && spell.auraStacks(rider, shield))
                    spell.setAuraStacks(rider, shield, stacks - 1);
                return;
            }
        }
    }
}
