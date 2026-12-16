/**
 * The holidays' lesser spells on 3.3.5a: Hallow's End's tricks and treats, the Brew of the Month Club's brews, the
 * Lunar Festival's blessing, Winter Veil's mistletoe and reindeer; and Ahune's summoning at his Ice Stone.
 *
 * From the client's Spell.dbc: each spell below and what its text says. From TrinityCore 3.3.5: which spell follows
 * which, the chances (a trick or a treat alike, each of six tricks alike, one in three for an upset tummy, one in two
 * for a pink elekk), and Ahune's eleven seconds and his place.
 */
module dmangos.content.holidays_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum ubyte female = 1;

    /// Trick or Treat (an innkeeper's): a treat, or a trick.
    @spell("spell_wrath_trick_or_treat") @spellIds(24_751, 24_714, 24_750)
    struct TrickOrTreat
    {
        private enum uint trickOrTreat = 24_751, trick = 24_714, trickPicked = 24_750, treat = 24_715,
            recently = 24_755;
        // a man's, a woman's: no costume but a frog's shape (24753), leper gnome, pirate, ghost, ninja, skeleton
        private static immutable uint[2][6] tricks = [[24_753, 24_753], [24_712, 24_713], [24_708, 24_709],
            [24_735, 24_736], [24_710, 24_711], [24_723, 24_723]];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (!e.target.isPlayer)
                return;
            switch (it.spellId)
            {
            case trickOrTreat:
                it.castSpell(e.caster, it.random(2) ? trick : treat, e.target);
                it.castSpell(e.caster, recently, e.target);
                break;
            case trick:
                it.castSpell(e.target, trickPicked, e.target);
                break;
            default:
                it.castSpell(e.caster, tricks[it.random(cast(uint) tricks.length)][it.genderOf(e.target) == female],
                    e.target);
            }
        }
    }

    /// Tricky Treat eaten while the last one's rush is on, after more than three of them: it may upset the tummy.
    @spell("spell_wrath_tricky_treat") @spellIds(44_436)
    struct TrickyTreat
    {
        private enum uint rush = 42_965, sugar = 42_919, upsetTummy = 42_966, enough = 3, chance = 33;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            it.consume();
            if (it.hasAura(e.caster, rush) && it.auraStacks(e.caster, sugar) > enough && it.random(100) < chance)
                it.castSpell(e.caster, upsetTummy, e.caster);
        }
    }

    /// Create Water Bucket: the barrel splashes.
    @spell("spell_wrath_water_barrel") @spellIds(42_144)
    struct WaterBarrel
    {
        private enum uint splash = 43_244, justLooted = 44_410;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 1)
                return;
            it.consume();
            it.castSpell(e.target, splash, e.target);
            it.castSpell(e.target, justLooted, e.target);
        }
    }

    /// A brew's aura, and what comes when it is over.
    private immutable uint[2][5] brewsEnd = [
        [50_098, 50_099], // Wild Winter Pilsner: Unleash the Beast
        [49_864, 49_860], // Izzard's Ever Flavor: a belch
        [49_822, 50_072], // Metok's Bubble Bock: bubbles
        [49_738, 49_737], // Blackrock Lager: fire
        [49_869, 49_867], // Bartlett's Bitter Brew: out it comes
    ];

    /// ditto
    @spell("spell_wrath_brew_after_effect") @spellIds(50_098, 49_864, 49_822, 49_738, 49_869)
    struct BrewAfterEffect
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            foreach (ref brew; brewsEnd)
                if (brew[0] == it.spellId)
                    it.castSpell(e.target, brew[1], e.target);
        }
    }

    /// A Brew of the Month drunk: the empty bottle is kept, to be thrown; the Draenic Pale Ale (42264) may show a pink
    /// elekk, the Stranglethorn Brew (49962) the jungle.
    @spell("spell_wrath_brew_of_the_month")
    @spellIds(42_254, 42_255, 42_256, 42_257, 42_258, 42_259, 42_260, 42_261, 42_263, 42_264, 43_959, 43_961, 49_962)
    struct BrewOfTheMonth
    {
        private enum uint paleAle = 42_264, jungleMadness = 49_962, emptyBottle = 51_655, pinkElekk = 49_908,
            jungle = 50_010;

        void on(ref SpellContext it, const ref SpellCast e)
        {
            it.castSpell(e.caster, it.spellId == jungleMadness ? jungle : emptyBottle, e.caster);
            if (it.spellId == paleAle && it.random(2))
                it.castSpell(e.caster, pinkElekk, e.caster);
        }
    }

    /// Binary Brew: Gnomish Binary for the Alliance, Goblin Binary for the Horde.
    @spell("spell_wrath_binary_brew") @spellIds(50_243)
    struct BinaryBrew
    {
        private enum uint gnomish = 50_242, goblin = 50_246;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            import dmangos.content.brewfest : BrewfestMountTransformation;

            it.consume();
            const alliance = BrewfestMountTransformation.allianceRace(it.raceOf(e.caster));
            it.castSpell(e.caster, alliance ? gnomish : goblin, e.caster);
        }
    }

    /// The empty bottle thrown breaks on who is there.
    @spell("spell_wrath_empty_bottle") @spellIds(51_694)
    struct EmptyBottle
    {
        private enum uint onSomebody = 51_695;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.target)
                it.castSpell(e.caster, onSomebody, e.target);
        }
    }

    /// What one effect of a spell does to the one it hits.
    private struct Followed
    {
        uint spell;
        ubyte effect;
        uint casts;   /// this cast on itself (0: nothing)
        uint removes; /// this aura gone (0: none)
    }

    private immutable Followed[] followed = [
        Followed(43_876, 0, 0, 43_883),  // Dismount Ram
        Followed(49_466, 1, 47_523),     // the mole machine's way into the Grim Guzzler
        Followed(26_393, 1, 26_394),     // Elune's Blessing: the quest of that name (8868)
    ];

    /// ditto
    @spell("spell_wrath_holiday_followed") @spellIds(43_876, 49_466, 26_393)
    struct HolidayFollowed
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            foreach (ref next; followed)
            {
                if (next.spell != it.spellId || next.effect != e.effect || !e.target)
                    continue;
                it.consume();
                if (next.casts)
                    it.castSpell(e.target, next.casts, e.target);
                if (next.removes)
                    it.removeAura(e.target, next.removes);
            }
        }
    }

    /// Mistletoe: a kiss leaves the kissed something (Create Mistletoe, Holly, Snowflakes).
    @spell("spell_wrath_mistletoe") @spellIds(26_218)
    struct Mistletoe
    {
        private static immutable uint[3] gifts = [26_206, 26_207, 45_036];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            it.consume();
            it.castSpell(e.caster, gifts[it.random(cast(uint) gifts.length)], e.target);
        }
    }

    /// Reindeer Transformation (Fresh Holly, Preserved Holly): the mount becomes a reindeer as fast, flying if it flew.
    @spell("spell_wrath_reindeer") @spellIds(25_860)
    struct ReindeerTransformation
    {
        private enum uint fastFlying = 44_825, flying = 44_824, swift = 25_859, reindeer = 25_858;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            const flew = it.fliesMounted(e.caster);
            const rate = it.dismount(e.caster);
            if (rate <= 0)
                return;
            const fast = rate >= 1.99f;
            it.castSpell(e.caster, flew ? (fast ? fastFlying : flying) : (fast ? swift : reindeer), e.caster);
        }
    }

    private enum Tag ahuneCalled = tag!"holidays.ahune_called";
    private enum uint ahuneBunny = 25_745;

    /// The Ice Stone disturbed (its menu's script has its reader cast the Summoning Rhyme, 45926): Ahune is called.
    @spell("spell_wrath_ahune_summoning_rhyme") @spellIds(45_926)
    struct AhuneSummoningRhyme
    {
        private enum uint bonfire = 45_930;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect != 0)
                return;
            EntityRef[1] bunny;
            if (it.creaturesNearby(e.target, ahuneBunny, 200, bunny[]))
                it.signal(bunny[0], ahuneCalled);
        }

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            it.castSpell(e.target, bonfire, e.target);
            it.removeAura(e.target, it.spellId);
        }
    }

    /// Where Ahune rises: he does, eleven seconds after he is called, once at a time, until he is beaten.
    @creature("npc_wrath_ph_ahune_summon_loc_bunny")
    struct AhuneRises
    {
        private enum uint ahune = 25_740, summoningVisual = 45_937, resurfaces = 46_402;
        private static immutable Location place = Location(-99.1021, -233.75261, -1.2229697, 1.567972);
        // own timers: it fights nobody.
        enum Step : ubyte { water, rise }
        Schedule!Step steps;
        bool called, beaten;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != ahuneCalled || called || beaten)
                return;
            called = true;
            me.castSelf(summoningVisual, triggered: true);
            steps.after(Step.water, 10.seconds);
            steps.after(Step.rise, 11.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.water)
                return cast(void) me.castSelf(resurfaces, triggered: true);
            me.removeAura(me.self, summoningVisual);
            called = cast(bool) me.summon(ahune, place);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (e.summoned.entry != ahune)
                return;
            called = false;
            beaten = beaten || !e.gone;
        }
    }
}
