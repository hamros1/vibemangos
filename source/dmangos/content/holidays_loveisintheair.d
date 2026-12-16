/**
 * Love is in the Air's quests and toys (3.3.5a): the Crown Chemical Co.'s trail through Stormwind and Orgrimmar, and
 * the Romantic Picnic Basket. The boss is `dmangos.content.holidays_crownchemical`.
 *
 * From the client's data: each spell below (what its effects' values name), the area triggers' places, the quests'
 * credits. From TrinityCore 3.3.5: which area trigger does what, the goblin's models, and how often a sample's effect
 * ends early (30% each minute).
 */
module dmangos.content.holidays_loveisintheair;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint uniform = 71_450, contraband = 71_459;

    /// "Something Stinks" (24536, 24655): a guard's perfume analyzed is gone for twenty seconds, then it reeks again.
    @spell("spell_wrath_love_guards_perfume") @spellIds(70_192, 71_507, 71_508)
    struct GuardsPerfume
    {
        enum uint analysis = 70_192, heavilyPerfumed = 71_507, recentlyAnalyzed = 71_508;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (it.spellId != analysis || e.effect != 0)
                return;
            it.consume();
            it.removeAura(e.target, heavilyPerfumed);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (it.spellId == heavilyPerfumed)
                it.castSpell(e.target, recentlyAnalyzed, e.target);
            else if (it.spellId == recentlyAnalyzed && e.expired)
                it.castSpell(e.target, heavilyPerfumed, e.target);
        }
    }

    /// Sample Satisfaction: each minute it may be over, and the sampler can be sold another.
    @spell("spell_wrath_love_sample_satisfaction") @spellIds(69_438)
    struct SampleSatisfaction
    {
        enum uint over = 30; // percent, each minute (TrinityCore's)

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            if (it.random(100) < over)
                it.removeAura(e.target, it.spellId);
        }
    }

    /// Crown Parcel Service Uniform: a goblin courier; taken off, the crate it carries is gone.
    @spell("spell_wrath_love_service_uniform") @spellIds(uniform)
    struct ServiceUniform
    {
        enum uint goblinMan = 31_002, goblinWoman = 31_003;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect == 0)
                it.transformModel(e.target, it.genderOf(e.target) == 1 ? goblinWoman : goblinMan);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect == 0)
                it.removeAura(e.target, contraband);
        }
    }

    /// Crown Chemical Co. Supplies handed over: out of the uniform.
    @spell("spell_wrath_love_supplies_delivered") @spellIds(71_522, 71_539)
    struct SuppliesDelivered
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.removeAura(e.target, uniform);
        }
    }

    /// A place of the trail: the quest, what its visitor must wear (0: nothing) and is given.
    private struct TrailPlace
    {
        uint trigger;
        uint quest;
        uint wears;
        uint casts;
        uint guard;    /// who hurries the courier on
        uint searched; /// the mark of a place seen already (0: none)
    }

    private enum uint stormwindSentry = 38_065, orgrimmarGuard = 37_671;
    private immutable TrailPlace[] trail = [
        // "Pilfering Perfume": the crate, outside the city, in the uniform; and back to the quest's giver with it
        TrailPlace(5703, 24_656, uniform, contraband, stormwindSentry),
        TrailPlace(5705, 24_541, uniform, contraband, orgrimmarGuard),
        TrailPlace(5704, 24_656, contraband, 71_522), TrailPlace(5706, 24_541, contraband, 71_539),
        // "Hot On The Trail": the bank, the auction house, the barber shop (Searching the Bank and its kin)
        TrailPlace(5710, 24_849, 0, 71_713, 0, 71_734), TrailPlace(5711, 24_849, 0, 71_745, 0, 71_739),
        TrailPlace(5712, 24_849, 0, 71_752, 0, 71_742), TrailPlace(5715, 24_851, 0, 71_759, 0, 71_734),
        TrailPlace(5714, 24_851, 0, 71_760, 0, 71_739), TrailPlace(5716, 24_851, 0, 71_758, 0, 71_742),
    ];

    /// The trail's places.
    @areaTrigger("at_wrath_crown_chemical_trail")
    struct CrownChemicalTrail
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.consume(); // (the quest is not done by coming here alone)
            foreach (ref place; trail)
            {
                if (place.trigger != e.trigger)
                    continue;
                if (at.questStatus(e.player, place.quest) != QuestProgress.incomplete
                    || (place.wears && !at.hasAura(e.player, place.wears)) || at.hasAura(e.player, place.casts)
                    || (place.searched && at.hasAura(e.player, place.searched)))
                    return;
                at.castSpell(e.player, place.casts, e.player);
                if (const guard = place.guard ? at.creatureNear(place.guard, e.at, 40) : EntityRef.init)
                    at.signal(guard, crateTaken);
            }
        }
    }

    private enum Tag crateTaken = tag!"loveisintheair.crate_taken";

    /// A guard of the Crown's supplies hurries the courier on.
    @creature("npc_wrath_crown_supply_guard")
    struct CrownSupplyGuard
    {
        // "That crate won't deliver itself, friend. Get a move on!", "Time is money, friend. Go go go!",
        // "The Lovely Merchant is waiting for that. Hurry it up!"
        private static immutable uint[3] lines = [38_024, 38_022, 38_023];

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == crateTaken)
                me.sayText(lines[me.random(cast(uint) lines.length)]);
        }
    }

    /// "Hot On The Trail": Snivel Rustrocket caught in a bank (a rocket in the face) and in an auction house (a
    /// blinding flash), and gone. (Those in the barber shops have their world data's scripts.)
    @creature("npc_wrath_snivel_on_the_run")
    struct SnivelOnTheRun
    {
        private enum uint stormwindBank = 38_334, orgrimmarBank = 38_337, rocket = 71_715, blind = 71_750;
        private enum uint asks = 6, talks = 1, laughs = 11, points = 25;
        // own timers: a short scene, of one of two kinds, and gone.
        enum Step : ubyte { begin, first, second, third, escape, gone }
        Schedule!Step steps;

        private static bool atBank(uint entry) pure nothrow @nogc @safe
        {
            return entry == stormwindBank || entry == orgrimmarBank;
        }

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.begin, 2.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            const bank = atBank(me.self.entry);
            final switch (step)
            {
            case Step.begin:
                me.emote(bank ? asks : talks);
                steps.after(Step.first, 1.seconds);
                break;
            // "What are you staring at?..."; "That's right, I'd like to list some of these 'fireworks'."
            case Step.first:
                me.sayText(bank ? 38_276 : 38_285);
                steps.after(Step.second, 3.seconds);
                break;
            case Step.second: // "This'll teach you to mind your own business!"; "Those'll net me a nice profit..."
                me.emote(bank ? laughs : talks);
                me.sayText(bank ? 38_253 : 38_286);
                steps.after(bank ? Step.escape : Step.third, 3.seconds);
                break;
            case Step.third:
                me.emote(points);
                me.sayText(38_287); // "You... Don't think I don't see you. Leave me alone!"
                steps.after(Step.escape, 1.seconds);
                break;
            case Step.escape:
                EntityRef[1] seeker;
                if (me.playersNearby(20, seeker[]))
                    me.castSpell(bank ? rocket : blind, seeker[0]);
                steps.after(Step.gone, 2.seconds);
                break;
            case Step.gone:
                me.despawn();
                break;
            }
        }
    }

    /// Romantic Picnic: those at the basket eat and drink until they move; two of them together, hearts.
    @spell("spell_wrath_romantic_picnic") @spellIds(45_102)
    struct RomanticPicnic
    {
        enum uint meal = 45_103, basketCheck = 45_119, eats = 45_120, drinks = 45_121, together = 45_123;
        enum float beside = 11; // (twice TrinityCore's interaction distance)

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect != 0 || !e.target.isPlayer)
                return;
            it.castSpell(e.target, meal, e.target);
        }

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            it.castSpell(e.target, basketCheck, e.target);
            it.castSpell(e.target, it.random(2) ? eats : drinks, e.target);
            EntityRef[20] guests;
            foreach (guest; guests[0 .. it.playersNear(e.target, beside, guests[])])
                if (guest != e.target && it.hasAura(guest, it.spellId))
                {
                    it.castSpell(guest, together, guest);
                    it.castSpell(e.target, together, e.target);
                    return;
                }
            it.removeAura(e.target, together);
        }

        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, together); }
    }
}
