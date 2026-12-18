/**
 * 3.3.5a's own set bonuses, tiers 7 to 10, that do something when a spell lands, a talent's effect comes or goes: the
 * tooltip of each (Spell.dbc) gives what it does, the world database's `spell_proc` on which spells. Those that change
 * an amount the server works out are in `dmangos.world.spells.setbonuses`.
 */
module dmangos.content.setbonuses_wrath;

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.content.itemprocs : percentOf;
    import dmangos.content.setbonuses : catForm, isBear;
    import dmangos.scripting;

    /// A share of a hit or a heal spread over a damage or healing over time, what the last one had left added to it
    /// (TrinityCore's `CastDelayedSpellWithPeriodicAmount`; the tooltips do not say).
    private struct Rolling
    {
        uint aura;
        uint spell;
        int ticks; /// its duration over its period
    }

    private immutable Rolling[] rollings = [
        Rolling(70_723, 71_023, 2), // the druid's Languish: "your spell's damage over $71023d"
        Rolling(64_890, 64_891, 3), // the paladin's Holy Mending
        Rolling(70_770, 70_772, 3), // the priest's Blessed Healing
        Rolling(64_928, 64_930, 2), // the shaman's Electrified
        Rolling(67_228, 71_824, 3), // its Lava Burst
        Rolling(70_808, 70_809, 3), // its Chained Heal
    ];

    @spell("spell_wrath_set_rolling") @spellIds(70_723, 64_890, 70_770, 64_928, 67_228, 70_808)
    struct RollingShare
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            foreach (ref rolling; rollings)
                if (rolling.aura == it.spellId)
                {
                    const share = percentOf(e.damage, e.amount);
                    if (!e.by || share <= 0)
                        return it.refuse();
                    it.consume();
                    const tick = (share + it.periodicLeft(e.by, rolling.spell, e.target)) / rolling.ticks;
                    it.castCustom(e.target, rolling.spell, e.by, [tick, 0, 0]);
                }
        }
    }

    /// The druid's: "Your Rejuvenation spell also provides an instant heal for your target", of a tick's amount.
    @spell("spell_wrath_set_rejuvenation")
    @spellIds(774, 1058, 1430, 2090, 2091, 3627, 8910, 9839, 9840, 9841, 25_299, 26_981, 26_982, 48_440, 48_441)
    struct RejuvenationAtOnce
    {
        enum uint nightsong = 64_760, heal = 64_801;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect == 0 && e.amount > 0 && it.hasAura(e.caster, nightsong))
                it.castCustom(e.caster, heal, e.target, [e.amount, 0, 0]);
        }
    }

    /// The druid's: "When you gain Clearcasting from your Omen of Clarity talent", Omen of Doom.
    @spell("spell_wrath_set_omen_of_doom") @spellIds(16_870)
    struct OmenOfDoom
    {
        enum uint lasherweave = 70_718, doom = 70_721;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (it.hasAura(e.target, lasherweave))
                it.castSpell(e.target, doom, e.target);
        }
    }

    /// The feral druid's: "While in Bear Form", Evasion by Lacerate and Swipe; in Cat Form, Agile by Mangle and Shred.
    @spell("spell_wrath_set_feral_relic") @spellIds(67_353)
    struct FeralRelic
    {
        enum uint evasion = 67_354, agile = 67_355;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const bear = isBear(it, e.target);
            if (!bear && !it.hasAura(e.target, catForm))
                return it.refuse();
            it.consume();
            it.castSpell(e.target, bear ? evasion : agile, e.target);
        }
    }

    /// The hunter's: "a chance to grant your pet $68130s1 attack power" (the spell's own target is the pet).
    @spell("spell_wrath_set_pet_greatness") @spellIds(67_151)
    struct PetGreatness
    {
        enum uint greatness = 68_130;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            it.castSpell(e.target, greatness, e.target);
        }
    }

    /**
     * The mage's: "a chance for the effect of your Missile Barrage, Hot Streak, or Brain Freeze talent not to be
     * consumed" (tier 8: it comes back), and Pushing the Limit "when the effect of the talent is consumed" (tier 10).
     */
    @spell("spell_wrath_set_mage_talents") @spellIds(48_108, 44_401, 57_761)
    struct MageTalentSpent
    {
        enum uint kirinTor = 64_869, bloodmage = 70_752, pushingTheLimit = 70_753;

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.expired || e.effect != 0)
                return;
            const keeps = it.auraAmount(e.target, kirinTor);
            if (keeps > 0 && it.random(100) < keeps)
                it.castSpell(e.target, it.spellId, e.target);
            if (it.hasAura(e.target, bloodmage))
                it.castSpell(e.target, pushingTheLimit, e.target);
        }
    }

    /// The holy paladin's: "While your Divine Illumination talent is active, your healing spells are $71166s1% stronger."
    @spell("spell_wrath_set_divine_illumination") @spellIds(31_842)
    struct DivineIllumination
    {
        enum uint lightsworn = 70_755, stronger = 71_166;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (it.hasAura(e.target, lightsworn))
                it.castSpell(e.target, stronger, e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, stronger); }
    }

    /// The retribution paladin's: "a $h% chance to reset the cooldown on your Divine Storm ability", by 70769's dummy.
    @spell("spell_wrath_set_divine_storm") @spellIds(70_765)
    struct DivineStormReady
    {
        enum uint reset = 70_769;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            it.castSpell(e.target, reset, e.target);
        }
    }

    /// The elemental shaman's: Lightning Bolt and Chain Lightning "reduce the remaining cooldown on your Elemental
    /// Mastery talent".
    @spell("spell_wrath_set_elemental_mastery") @spellIds(70_811)
    struct ElementalMasterySooner
    {
        enum uint elementalMastery = 16_166;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            it.shortenCooldown(e.target, elementalMastery, e.amount);
        }
    }

    /// Its other: Lava Burst "causes your Flame Shock effect on the target to deal at least two additional periodic
    /// damage ticks": its amount in seconds, two periods of three.
    @spell("spell_wrath_set_flame_shock") @spellIds(70_817)
    struct FlameShockLonger
    {
        static immutable uint[] flameShocks = [8050, 8052, 8053, 10_447, 10_448, 29_228, 25_457, 49_232, 49_233];

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            foreach (shock; flameShocks)
                if (e.by && it.periodicLeft(e.by, shock, e.target))
                    it.extendAura(e.by, shock, e.amount * 1000);
        }
    }

    /// The enhancement shaman's: "Each time the beneficial effect of your Maelstrom Weapon talent reaches 5 charges",
    /// Maelstrom Power by a chance.
    @spell("spell_wrath_set_maelstrom_power") @spellIds(53_817)
    struct MaelstromPower
    {
        enum uint frostWitch = 70_832, power = 70_831;
        enum full = 5;

        void on(ref SpellContext it, const ref AuraStacked e)
        {
            if (e.stacks == full && it.random(100) < it.auraAmount(e.target, frostWitch))
                it.castSpell(e.target, power, e.target);
        }
    }

    /**
     * The warrior's: "a $s1% chance for your Bloodsurge and Sudden Death talents to grant 2 charges of their effect
     * instead of 1, reduce the global cooldown on Execute or Slam ..., and for the duration of the effect to be
     * increased by $s2%". The second charge is the effect once more when the first is spent.
     */
    @spell("spell_wrath_set_extra_charge") @spellIds(46_916, 52_437)
    struct ExtraCharge
    {
        enum uint ymirjar = 70_847, slam = 46_916, slamSooner = 71_072, executeSooner = 71_069;
        enum int slamMs = 5000, suddenDeathMs = 10_000, again = 1;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            const sooner = it.spellId == slam ? slamSooner : executeSooner;
            if (e.effect != 0 || it.hasAura(e.target, sooner) || it.random(100) >= it.auraAmount(e.target, ymirjar))
                return;
            it.setAuraValue(e.target, it.spellId, again);
            it.extendAura(e.target, it.spellId, it.spellId == slam ? slamMs : suddenDeathMs);
            it.castSpell(e.target, sooner, e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect == 0 && !e.expired && e.value == again)
                it.castSpell(e.target, it.spellId, e.target);
        }
    }

    /// The hunter's: "Your ranged attack speed is increased by $s1% while Aspect of the Viper is active."
    @spell("spell_wrath_set_vicious_viper") @spellIds(34_074)
    struct ViciousViper
    {
        enum uint cryptstalker = 60_144, vicious = 61_609;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect == 0 && it.hasAura(e.target, cryptstalker))
                it.castSpell(e.target, vicious, e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, vicious); }
    }

    /// The Sigil of the Unfaltering Knight's kin: "struck by a movement-impairing effect", runic power.
    @spell("spell_wrath_item_runic_return") @spellIds(61_257)
    struct RunicReturn
    {
        enum uint runicReturn = 61_258;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!it.spellIs(e.spell, SpellTrait.slows) && !it.spellIs(e.spell, SpellTrait.roots))
                return it.refuse();
            it.consume();
            it.castSpell(e.target, runicReturn, e.target);
        }
    }
}
