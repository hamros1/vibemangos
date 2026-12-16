/**
 * Love is in the Air's boss (3.3.5a): the Crown Chemical Co.'s apothecaries in Shadowfang Keep, Hummel, Baxter and
 * Frye.
 *
 * From the client's Spell.dbc: each spell below and its amounts, the scents' auras (the world data's, on each of the
 * three), what neutralizes which. From TrinityCore 3.3.5's script and world data: who comes when and where, the timers,
 * and that Hummel lies down until his two colleagues have fallen. Lines are `broadcast_text`s.
 *
 * - He is spoken to ("Begin the battle."), or handed "You've Been Served" (14488): three lines, then the fight.
 * - Baxter joins six seconds in, Frye fourteen. Hummel and Baxter spray, Chain Reaction throws all near a table about;
 *   Frye tosses vials, whose spills burn on the floor for 25 seconds; from fifteen seconds on Crazed Apothecaries run
 *   in and blow themselves up.
 */
module dmangos.content.holidays_crownchemical;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint frye = 36_272, baxter = 36_565, vialBunny = 36_530, generator = 36_212, crownApothecary = 36_885;
    private enum uint alluringPerfume = 68_589, irresistibleCologne = 68_946, lingeringFumes = 68_704;
    private enum uint chainReaction = 68_821, summonTable = 69_218;

    /// To Hummel's colleagues: to your places; now fight.
    private enum Tag takePlace = tag!"crownchemical.take_place", joinFight = tag!"crownchemical.join_fight";

    /// The three's scents, and Frye's vials, are their own periodic auras.
    immutable SpellRule[] spellRules = [
        SpellRule(alluringPerfume, pulsesOnCreature: true), SpellRule(irresistibleCologne, pulsesOnCreature: true),
        SpellRule(lingeringFumes, pulsesOnCreature: true)];

    /// Apothecary Hummel.
    @creature("npc_wrath_apothecary_hummel")
    struct ApothecaryHummel
    {
        private enum uint menu = 10_847, served = 14_488, feignDeath = 29_266, summonAdd = 68_610;
        private static immutable Location baxterAt = Location(-210.359, 2214.61, 79.8476, 1.0472),
            fryeAt = Location(-205.196, 2214.55, 79.8469, 2.40855);

        private static immutable Beat[4] intro = [
            { 100, text: 38_586 },   // "Did they bother to tell you who I am and why I am doing this?"
            { 4000, text: 38_600 },  // "...or are they just using you like they do everybody else?"
            { 8000, text: 38_591 },  // "But what does it matter.  It is time for this to end."
            { 12_000, call: "fight" },
        ];
        static immutable Ability[] abilities = [
            { label: "perfumeSpray", spell: 68_607, first: span(3640), every: span(3640), when: check("standing") },
            { label: "table", spell: summonTable, first: span(15_000), every: span(25_000), when: check("standing"),
              triggered: true },
            { label: "chainReaction", spell: chainReaction, aim: Aim.self, first: span(15_200), every: span(25_000),
              when: check("standing") },
        ];
        Abilities!abilities casts;
        Sequence!intro words;
        // own timers: his colleagues and the apothecaries, whom he calls.
        enum Step : ubyte { baxterJoins, fryeJoins, callAdds, addsRun }
        Schedule!Step steps;
        EntityRef[2] colleagues;
        ubyte fallen;
        bool begun, down;

        bool standing(ref CreatureContext me) { return !down; }

        void on(ref CreatureContext me, const ref Spawned e) { prepare(me); }
        void on(ref CreatureContext me, const ref Reset e) { prepare(me); }

        private void prepare(ref CreatureContext me)
        {
            dismiss(me);
            steps.clear();
            fallen = 0;
            begun = down = false;
            me.setFaction(Faction.friendly);
            me.restoreNpcFlags();
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: false);
            me.removeAura(me.self, feignDeath);
            if (!me.hasAura(me.self, alluringPerfume))
                me.castSelf(alluringPerfume, triggered: true);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.deathPrevention(on: true);
            colleagues = [me.summon(baxter, baxterAt), me.summon(frye, fryeAt)];
        }

        private void dismiss(ref CreatureContext me)
        {
            foreach (ref one; colleagues)
            {
                if (one)
                    me.despawn(one);
                one = EntityRef.init;
            }
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.menu != menu)
                return;
            me.consume();
            me.closeGossip(e.player);
            begin(me);
        }

        void on(ref CreatureContext me, const ref QuestRewarded e)
        {
            if (e.quest == served)
                begin(me);
        }

        private void begin(ref CreatureContext me)
        {
            if (begun)
                return;
            begun = true;
            me.npcFlags(0);
            me.unitFlags(UnitFlag.immuneToPlayer);
            me.setFaction(Faction.monster);
            foreach (one; colleagues)
                me.signal(one, takePlace);
            words.start();
        }

        void fight(ref CreatureContext me)
        {
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.zoneCombat();
            steps.after(Step.baxterJoins, 6.seconds);
            steps.after(Step.fryeJoins, 14.seconds);
            steps.after(Step.callAdds, 15.seconds);
            EntityRef[8] staff;
            foreach (one; staff[0 .. me.creaturesNearby(crownApothecary, 100, staff[])])
                me.despawn(one);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.baxterJoins:
                me.sayText(38_592); // "Baxter! Get in here and help! NOW!"
                me.signal(colleagues[0], joinFight);
                break;
            case Step.fryeJoins:
                me.sayText(38_593); // "It is time, Frye!  Attack!"
                me.signal(colleagues[1], joinFight);
                break;
            case Step.callAdds:
                me.sayText(38_594); // "Apothecaries! Give your life for the Crown!"
                goto case;
            case Step.addsRun:
                EntityRef[4] doors;
                foreach (one; doors[0 .. me.creaturesNearby(generator, 150, doors[])])
                    me.castAs(one, summonAdd, one, triggered: true);
                steps.after(Step.addsRun, msecs(4000 + me.random(2001)));
                break;
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (down || e.after)
                return;
            down = true;
            me.sayText(38_597); // "...please don't think less of me."
            if (fallen >= colleagues.length) // this blow is his last
                return cast(void) me.deathPrevention(on: false);
            me.interrupt(me.self);
            me.removeAura(me.self, alluringPerfume);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.uninteractible);
            me.castSelf(feignDeath, triggered: true);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            foreach (ref one; colleagues)
                if (one == e.summoned)
                    one = EntityRef.init;
            if (e.gone || (e.summoned.entry != baxter && e.summoned.entry != frye))
                return;
            fallen++;
            if (down && fallen >= colleagues.length)
                end(me);
        }

        private void end(ref CreatureContext me)
        {
            me.deathPrevention(on: false);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.removeAura(me.self, feignDeath);
            me.dieBeaten();
        }

        void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }

        void on(ref CreatureContext me, const ref Died e) { steps.clear(); }
    }

    /// Baxter and Frye alike: friendly till the fight is asked for, at their places while Hummel speaks.
    private mixin template Colleague(float x, float y, float z, int lastWords)
    {
        private enum uint place = 1, atWork = 69; // (EMOTE_STATE_USE_STANDING)

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == takePlace)
            {
                me.unitFlags(UnitFlag.immuneToPlayer);
                me.setFaction(Faction.monster);
                me.moveTo(Location(x, y, z, 0), place);
            }
            else if (e.id == joinFight)
            {
                me.emoteState(0);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.zoneCombat();
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == place && !me.inCombat)
                me.emoteState(atWork);
        }

        void on(ref CreatureContext me, const ref Died e) { me.sayText(lastWords); }
    }

    /// Apothecary Baxter.
    @creature("npc_wrath_apothecary_baxter")
    struct ApothecaryBaxter
    {
        static immutable Ability[] abilities = [
            { label: "cologneSpray", spell: 68_948, first: span(7000), every: span(4000) },
            { label: "table", spell: summonTable, first: span(12_000), every: span(25_000), triggered: true },
            { label: "chainReaction", spell: chainReaction, aim: Aim.self, first: span(12_200), every: span(25_000) },
        ];
        Abilities!abilities casts;

        // "It has been the greatest honor of my life to serve with you, Hummel."
        mixin Colleague!(-221.4115, 2206.825, 79.93151, 38_595);
    }

    /// Apothecary Frye: his vials are Lingering Fumes' own (below).
    @creature("npc_wrath_apothecary_frye")
    struct ApothecaryFrye
    {
        mixin Colleague!(-196.2483, 2197.224, 79.9315, 38_596); // "Great. We're not gutless, we're incompetent."
    }

    /// A Crazed Apothecary: at a player, and gone with a bang beside one.
    @creature("npc_wrath_crazed_apothecary")
    struct CrazedApothecary
    {
        private enum uint unstableReaction = 68_957;
        private enum float beside = 5; // (it stands at arm's length: four and a bit)
        // own timers: it looks whether it has reached its foe.
        enum Step : ubyte { run, look }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.run, 500.msecs); }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.run:
                EntityRef[5] party;
                const near = me.playersNearby(100, party[]);
                if (!near)
                    return me.despawn();
                me.attack(party[me.random(cast(uint) near)]);
                steps.every(Step.look, 500.msecs);
                break;
            case Step.look:
                const foe = me.victim;
                if (foe && me.distanceTo(foe) <= beside)
                    me.castSelf(unstableReaction, triggered: true);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Evaded e) { me.despawn(); }
    }

    /// Frye's vials: at each enemy Lingering Fumes finds (its starter), one at a spot near it where none lies; a spill
    /// where it breaks.
    @spell("spell_wrath_frye_vials") @spellIds(68_965, 68_966, 69_038)
    struct FryesVials
    {
        private enum uint starter = 68_965, perfumeLanded = 68_966, cologneLanded = 69_038;
        private enum uint lockdown = 69_039, throwPerfume = 68_799, throwCologne = 68_841;
        private enum uint perfumeSpill = 68_798, cologneSpill = 68_614;
        private enum float near = 4; // (Validate Area's radius, 68644)

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (!e.target)
                return;
            if (it.spellId != starter)
            {
                it.castSpell(e.target, it.spellId == perfumeLanded ? perfumeSpill : cologneSpill, e.target);
                return;
            }
            if (!it.inCombat(e.caster))
                return;
            EntityRef[24] spots;
            size_t free;
            foreach (spot; spots[0 .. it.creaturesNearby(e.target, vialBunny, near, spots[])])
                if (!it.hasAura(spot, lockdown))
                    spots[free++] = spot;
            if (!free)
                return;
            const spot = spots[it.random(cast(uint) free)];
            it.castSpell(spot, lockdown, spot);
            it.castSpell(e.caster, it.random(2) ? throwPerfume : throwCologne, spot);
        }
    }

    /// A spill burns who stands in it, each second.
    @spell("spell_wrath_crownchemical_spill") @spellIds(68_798, 68_614)
    struct ScentSpill
    {
        private enum uint perfumeSpill = 68_798, perfumeBurns = 68_927, cologneBurns = 68_934;

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                it.castSpell(e.caster, it.spellId == perfumeSpill ? perfumeBurns : cologneBurns, e.target);
        }
    }

    /// The Perfume and the Cologne Neutralizer: one scent at a time, the other's and what burns taken away.
    @spell("spell_wrath_scent_neutralizer") @spellIds(68_529, 68_530)
    struct ScentNeutralizer
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.value > 0)
                it.removeAura(e.caster, e.value); // (the effects' values: 68530 and 68927, 68529 and 68614)
        }
    }
}
