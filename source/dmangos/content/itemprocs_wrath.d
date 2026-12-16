/**
 * 3.3.5a's trinkets, weapons and set pieces whose equip aura procs something its data does not say: the tooltip of
 * each (Spell.dbc) gives what it does, the world database's `spell_proc` how often. Spells alike share a table.
 */
module dmangos.content.itemprocs_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// `ChrClasses.dbc`
    private enum : ubyte
    {
        warrior = 1, paladin = 2, hunter = 3, rogue = 4, priest = 5, deathKnight = 6, shaman = 7, mage = 8,
        warlock = 9, druid = 11
    }

    private enum ubyte offHand = 1, ranged = 2;

    private int percentOf(uint amount, int percent)
    {
        return cast(int)(cast(long) amount * percent / 100);
    }

    /// Whether `who` would be below `percent` of its health with `less` of it gone.
    private bool isBelow(ref SpellContext it, EntityRef who, int percent, uint less = 0)
    {
        const health = it.health(who);
        return (health > less ? health - less : 0) * 100UL < cast(ulong) it.maxHealth(who) * percent;
    }

    /// The tanks' trinkets: "Melee attacks which reduce you below $s1% health" (their data's spell).
    @spell("spell_wrath_item_low_health_guard") @spellIds(45_057, 52_420, 71_634, 71_640, 75_475, 75_481)
    struct LowHealthGuard
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!isBelow(it, e.target, e.amount))
                it.refuse();
        }
    }

    /// The Crystal Spire of Karabor: "If your target is below $s1% health", before the heal.
    @spell("spell_wrath_item_crystal_spire") @spellIds(40_971)
    struct CrystalSpire
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.by || !isBelow(it, e.by, e.amount, less: e.damage))
                it.refuse();
        }
    }

    /// An aura whose effect `effect` procs a spell its data does not name, at the bearer, at the other side, or both.
    private struct Follow
    {
        uint aura;
        ubyte effect;
        uint own;
        uint others;
    }

    private immutable Follow[] follows = [
        Follow(23_780, 1, 23_781), // Aegis of Preservation: Aegis Heal
        Follow(33_896, 2, 33_898), // Desperate Defense: Desperate Rage
        Follow(28_847, 0, 28_848), // Healing Touch Refund
        Follow(28_849, 0, 28_850), // the Totem of Flowing Water's Lesser Healing Wave
        Follow(13_234, 0, 13_235), // the Harm Prevention Belt: Forcefield Collapse
        Follow(59_915, 0, 59_914), // Discerning Eye of the Beast: $s1% of its mana
        Follow(27_522, 0, 29_471, 27_526), // Mana Drain, gained and drained
        Follow(40_336, 0, 29_471, 27_526),
    ];

    @spell("spell_wrath_item_proc_follow") @spellIds(23_780, 33_896, 28_847, 28_849, 13_234, 59_915, 27_522, 40_336)
    struct ProcFollow
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            foreach (ref follow; follows)
                if (follow.aura == it.spellId && follow.effect == e.effect)
                {
                    it.consume();
                    it.castSpell(e.target, follow.own, e.target);
                    if (follow.others && e.by)
                        it.castSpell(e.target, follow.others, e.by);
                }
        }
    }

    /// An aura that does a share of the damage or healing that set it off (`percent` 0: its amount).
    private struct Share
    {
        uint aura;
        uint spell;
        bool atOther;
        int percent;
    }

    private immutable Share[] shares = [
        Share(39_372, 39_373), // Frozen Shadoweave: the wearer healed
        Share(37_381, 37_382), // the beast lord's: the pet healed (the spell's own target)
        Share(71_875, 71_879, atOther: true), // the Black Bruise's Necrotic Touch
        Share(71_877, 71_879, atOther: true),
        Share(26_467, 26_470, atOther: true, percent: 15), // the Scarab Brooch: "up to 15% of the amount healed"
    ];

    @spell("spell_wrath_item_proc_share") @spellIds(39_372, 37_381, 71_875, 71_877, 26_467)
    struct ProcShare
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            foreach (ref share; shares)
                if (share.aura == it.spellId)
                {
                    const value = percentOf(e.damage, share.percent ? share.percent : e.amount);
                    if (value <= 0 || (share.atOther && !e.by))
                        return it.refuse();
                    it.consume();
                    it.castCustom(e.target, share.spell, share.atOther ? e.by : e.target, [value, 0, 0]);
                }
        }
    }

    /// The Swift Hand of Justice: "Heals you for $s1% of your maximum health".
    @spell("spell_wrath_item_swift_hand_of_justice") @spellIds(59_906)
    struct SwiftHandOfJustice
    {
        enum uint heal = 59_913;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            it.castCustom(e.target, heal, e.target, [percentOf(it.maxHealth(e.target), e.amount), 0, 0]);
        }
    }

    /// Val'anyr's Blessing of Ancient Kings: a shield for 15% of each heal, adding up to 20,000 on one target.
    @spell("spell_wrath_item_ancient_kings") @spellIds(64_411)
    struct AncientKings
    {
        enum uint protection = 64_413;
        enum percent = 15, most = 20_000; // (the most: TrinityCore's; no tooltip has it)

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.healing || !e.by || percentOf(e.damage, percent) <= 0)
                return it.refuse();
            it.consume();
            const shield = it.auraAmount(e.by, protection) + percentOf(e.damage, percent);
            it.castCustom(e.target, protection, e.by, [shield < most ? shield : most, 0, 0]);
        }
    }

    /// A trinket that gathers `charge`s and lets `burst` go at the target with the `at`th.
    private struct Capacitor
    {
        uint aura;
        uint charge;
        uint at;
        uint burst;
        uint offHandBurst;
    }

    private immutable Capacitor[] capacitors = [
        Capacitor(37_657, 37_658, 3, 37_661), // the Lightning Capacitor
        Capacitor(54_841, 54_842, 4, 54_843), // the Thunder Capacitor
        Capacitor(67_712, 67_713, 3, 67_714), // Reign of the Unliving
        Capacitor(67_758, 67_759, 3, 67_760), // Reign of the Dead
        Capacitor(71_406, 71_432, 8, 71_433, 71_434), // the Tiny Abomination in a Jar: the hand that gave the last
        Capacitor(71_545, 71_432, 7, 71_433, 71_434),
    ];

    @spell("spell_wrath_item_capacitor") @spellIds(37_657, 54_841, 67_712, 67_758, 71_406, 71_545)
    struct CapacitorTrinket
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.by)
                return it.refuse();
            foreach (ref trinket; capacitors)
                if (trinket.aura == it.spellId)
                {
                    it.consume();
                    it.castSpell(e.target, trinket.charge, e.target);
                    if (it.auraStacks(e.target, trinket.charge) < trinket.at)
                        return;
                    it.removeAura(e.target, trinket.charge);
                    const off = trinket.offHandBurst && e.hand == offHand;
                    it.castSpell(e.target, off ? trinket.offHandBurst : trinket.burst, e.by);
                }
        }

        void on(ref SpellContext it, const ref AuraEnded e) // taken off: what it gathered goes
        {
            foreach (ref trinket; capacitors)
                if (trinket.aura == it.spellId)
                    it.removeAura(e.target, trinket.charge);
        }
    }

    /// A trinket's buff that starts at `stacks` of `bonus` and loses one each time it procs.
    private struct Waning
    {
        uint aura;
        uint bonus;
        ubyte stacks;
    }

    private immutable Waning[] wanings = [
        Waning(24_574, 24_575, 10), // Brittle Armor: the Zandalarian Hero Badge
        Waning(26_463, 26_464, 10), // Mercurial Shield: the Petrified Scarab
        Waning(24_658, 24_659, 12), // Unstable Power: the Zandalarian Hero Charm
        Waning(24_661, 24_662, 20), // Restless Strength: the Zandalarian Hero Medallion
        Waning(71_563, 71_564, 5), // Deadly Precision: the Nevermelting Ice Crystal (its bonus procs itself)
    ];

    @spell("spell_wrath_item_waning") @spellIds(24_574, 26_463, 24_658, 24_661, 71_563)
    struct WaningBonus
    {
        private static const(Waning)* of(uint spell)
        {
            foreach (ref waning; wanings)
                if (waning.aura == spell)
                    return &waning;
            return null;
        }

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            const waning = of(it.spellId);
            if (waning is null || e.effect != 0)
                return;
            it.castSpell(e.target, waning.bonus, e.target);
            it.setAuraStacks(e.target, waning.bonus, waning.stacks);
        }

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const waning = of(it.spellId);
            const stacks = waning is null ? 0 : it.auraStacks(e.target, waning.bonus);
            it.consume();
            if (stacks)
                it.setAuraStacks(e.target, waning.bonus, stacks - 1);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (const waning = of(it.spellId))
                it.removeAura(e.target, waning.bonus);
        }
    }

    /// Deadly Precision's bonus: each critical strike takes one; the last takes its one charge, and so the aura.
    @spell("spell_wrath_item_deadly_precision") @spellIds(71_564)
    struct DeadlyPrecision
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const stacks = it.auraStacks(e.target, it.spellId);
            if (stacks <= 1)
                return it.consume();
            it.refuse();
            it.setAuraStacks(e.target, it.spellId, stacks - 1);
        }
    }

    /// "Your highest stat is always chosen": Darkmoon Card: Greatness, Death's Choice and Death's Verdict.
    private struct StatChoice
    {
        uint aura;
        uint strength;
        uint agility;
        uint intellect;
        uint spirit;
    }

    private immutable StatChoice[] statChoices = [
        StatChoice(57_345, 60_229, 60_233, 60_234, 60_235),
        StatChoice(67_702, 67_708, 67_703),
        StatChoice(67_771, 67_773, 67_772),
    ];

    @spell("spell_wrath_item_highest_stat") @spellIds(57_345, 67_702, 67_771)
    struct HighestStat
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            foreach (ref choice; statChoices)
                if (choice.aura == it.spellId)
                {
                    uint best;
                    int most = -1;
                    void offer(uint spell, Stat stat)
                    {
                        const value = spell ? it.stat(e.target, stat) : -1;
                        if (value > most)
                        {
                            most = value;
                            best = spell;
                        }
                    }

                    offer(choice.strength, Stat.strength);
                    offer(choice.agility, Stat.agility);
                    offer(choice.intellect, Stat.intellect);
                    offer(choice.spirit, Stat.spirit);
                    it.castSpell(e.target, best, e.target);
                }
        }
    }

    /// Deathbringer's Will: one of the three of Northrend's forms that serve the class (which: TrinityCore's choice).
    @spell("spell_wrath_item_deathbringers_will") @spellIds(71_519, 71_562)
    struct DeathbringersWill
    {
        enum uint normal = 71_519;
        enum Form : ubyte { strength, agility, attackPower, criticalStrike, haste }
        static immutable uint[5] forms = [71_484, 71_485, 71_486, 71_491, 71_492];
        static immutable uint[5] heroicForms = [71_561, 71_556, 71_558, 71_559, 71_560];

        private static immutable(Form)[3] formsFor(ubyte playerClass)
        {
            with (Form)
                switch (playerClass)
                {
                case warrior, paladin, deathKnight: return [strength, criticalStrike, haste];
                case hunter: return [agility, criticalStrike, attackPower];
                case druid: return [strength, agility, haste];
                default: return [agility, haste, attackPower]; // a rogue, a shaman
                }
        }

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            const form = formsFor(it.classOf(e.target))[it.random(3)];
            it.castSpell(e.target, it.spellId == normal ? forms[form] : heroicForms[form], e.target);
        }
    }

    /// The Soul Preserver: the class's Healing Trance.
    @spell("spell_wrath_item_soul_preserver") @spellIds(60_510)
    struct SoulPreserver
    {
        private static uint tranceOf(ubyte playerClass)
        {
            switch (playerClass)
            {
            case druid: return 60_512;
            case paladin: return 60_513;
            case priest: return 60_514;
            case shaman: return 60_515;
            default: return 0;
            }
        }

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const trance = tranceOf(it.classOf(e.target));
            if (!trance)
                return it.refuse();
            it.consume();
            it.castSpell(e.target, trance, e.target);
        }
    }

    /// The Purified and the Shiny Shard of the Scale: Cauterizing Heal at a heal, Searing Flames at a damage spell.
    @spell("spell_wrath_item_shard_of_the_scale") @spellIds(69_755, 69_739)
    struct ShardOfTheScale
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const purified = it.spellId == 69_755;
            if (!e.by)
                return it.refuse();
            it.consume();
            it.castSpell(e.target, e.healing ? (purified ? 69_733 : 69_734) : (purified ? 69_729 : 69_730), e.by);
        }
    }

    /// Heartpierce: Invigoration in the power the wielder uses now.
    @spell("spell_wrath_item_heartpierce") @spellIds(71_880, 71_892)
    struct Heartpierce
    {
        enum uint normal = 71_880;
        enum uint catForm = 768, bearForm = 5487, direBearForm = 9634;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const heroic = it.spellId != normal;
            const playerClass = it.classOf(e.target);
            it.consume();
            if (playerClass == rogue || it.hasAura(e.target, catForm))
                it.castSpell(e.target, heroic ? 71_887 : 71_882, e.target); // energy
            else if (playerClass == warrior || it.hasAura(e.target, bearForm) || it.hasAura(e.target, direBearForm))
                it.castSpell(e.target, heroic ? 71_886 : 71_883, e.target); // rage
            else if (playerClass == deathKnight)
                it.castSpell(e.target, heroic ? 71_885 : 71_884, e.target); // runic power
            else
                it.castSpell(e.target, heroic ? 71_888 : 71_881, e.target); // mana
        }
    }

    /// A Shattered Sun pendant: the Light's for one exalted with the Aldor, the Arcane's with the Scryers.
    private struct SunwellPendant
    {
        uint aura;
        uint light;
        uint arcane;
        bool arcaneAtOther;
    }

    private immutable SunwellPendant[] pendants = [
        SunwellPendant(45_481, 45_479, 45_429, arcaneAtOther: true), // Acumen: Light's Wrath, Arcane Bolt
        SunwellPendant(45_482, 45_480, 45_428, arcaneAtOther: true), // Might: Light's Strength, Arcane Strike
        SunwellPendant(45_483, 45_432, 45_431), // Resolve: Light's Ward, Arcane Insight
        SunwellPendant(45_484, 45_478, 45_430, arcaneAtOther: true), // Restoration: Light's Salvation, Arcane Surge
    ];

    @spell("spell_wrath_item_sunwell_pendant") @spellIds(45_481, 45_482, 45_483, 45_484)
    struct SunwellPendantProc
    {
        enum uint aldor = 932, scryers = 934, arcaneBolt = 45_429;
        enum ubyte exalted = 7;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            foreach (ref pendant; pendants)
                if (pendant.aura == it.spellId)
                {
                    if (it.reputationRank(e.target, aldor) >= exalted)
                        it.castSpell(e.target, pendant.light, e.target);
                    else if (it.reputationRank(e.target, scryers) < exalted || (pendant.arcaneAtOther && !e.by)
                            || (pendant.arcane == arcaneBolt && e.healing)) // a bolt is not for one healed
                        return it.refuse();
                    else
                        it.castSpell(e.target, pendant.arcane, pendant.arcaneAtOther ? e.by : e.target);
                    it.consume();
                }
        }
    }

    /// The Mark of Conquest: a melee hit heals (its data's spell), a shot restores mana.
    @spell("spell_wrath_item_mark_of_conquest") @spellIds(33_510)
    struct MarkOfConquest
    {
        enum uint mana = 39_599;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.hand != ranged)
                return;
            it.consume();
            it.castSpell(e.target, mana, e.target);
        }
    }

    /// Echoes of Light (Althor's Abacus): one friend nearby, of those hurt if any is.
    @spell("spell_wrath_item_echoes_of_light") @spellIds(71_610, 71_641)
    struct EchoesOfLight
    {
        void on(ref SpellContext it, const ref TargetChecked e)
        {
            it.keepAtMost(1);
            if (it.health(e.target) >= it.maxHealth(e.target))
                it.exclude();
        }
    }

    /// Darkmoon Card: Illusion's barrier: "When the shield is removed by any means, you regain $60242s1 mana".
    @spell("spell_wrath_item_illusionary_barrier") @spellIds(57_350)
    struct IllusionaryBarrier
    {
        enum uint mana = 60_242;

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect == 0)
                it.castSpell(e.target, mana, e.target);
        }
    }

    /// Darkmoon Card: Madness: a kill brings one of the madnesses that serve the class.
    @spell("spell_wrath_item_aura_of_madness") @spellIds(39_446)
    struct AuraOfMadness
    {
        enum uint sociopath = 39_511, delusional = 40_997, kleptomania = 40_998, megalomania = 40_999,
            paranoia = 41_002, manic = 41_005, narcissism = 41_009, martyrComplex = 41_011, dementia = 41_404;
        enum int thisIsMadness = 21_954; // broadcast_text: "This is madness!"
        enum sayPercent = 10;
        static immutable uint[] fighter = [sociopath, delusional, kleptomania, paranoia, manic, martyrComplex];
        static immutable uint[] hybrid = [sociopath, delusional, kleptomania, megalomania, paranoia, manic, narcissism,
            martyrComplex, dementia];
        static immutable uint[] caster = [megalomania, paranoia, manic, narcissism, martyrComplex, dementia];
        static immutable uint[] marksman = [delusional, kleptomania, paranoia, manic, narcissism, martyrComplex];

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.consume();
            const playerClass = it.classOf(e.target);
            immutable(uint)[] madnesses = caster;
            if (playerClass == warrior || playerClass == rogue || playerClass == deathKnight)
                madnesses = fighter;
            else if (playerClass == paladin || playerClass == druid)
                madnesses = hybrid;
            else if (playerClass == hunter)
                madnesses = marksman;
            it.castSpell(e.target, madnesses[it.random(cast(uint) madnesses.length)], e.target);
            if (it.random(100) < sayPercent)
                it.say(e.target, thisIsMadness);
        }
    }

    /// Dementia: every five seconds 5% more or 5% less damage and healing, by chance.
    @spell("spell_wrath_item_dementia") @spellIds(41_404)
    struct Dementia
    {
        enum uint increased = 41_406, reduced = 41_409;

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            it.consume();
            if (it.random(2))
                it.castSpell(e.target, increased, e.target);
            else // (its data has +5 as the other's; its text says reduced)
                it.castCustom(e.target, reduced, e.target, [-5, -5, -5], 0b111);
        }
    }

    /// Shadowmourne: ten Soul Fragments unleash Chaos Bane; none is gathered while its strength lasts.
    @spell("spell_wrath_item_shadowmourne") @spellIds(71_903)
    struct Shadowmourne
    {
        enum uint fragment = 71_905, chaosBane = 71_904, chaosBaneStrength = 73_422, glow = 72_521, brightGlow = 72_523;
        enum brightAt = 6, unleashedAt = 10;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.by || it.health(e.by) == 0 || it.hasAura(e.target, chaosBaneStrength))
                return it.refuse();
            it.consume();
            it.castSpell(e.target, fragment, e.target);
            const fragments = it.auraStacks(e.target, fragment);
            if (fragments == 1)
                it.castSpell(e.target, glow, e.target);
            else if (fragments == brightAt)
            {
                it.removeAura(e.target, glow);
                it.castSpell(e.target, brightGlow, e.target);
            }
            else if (fragments >= unleashedAt)
            {
                it.removeAura(e.target, fragment);
                it.castSpell(e.target, chaosBaneStrength, e.target);
                it.castSpell(e.target, chaosBane, e.by);
            }
        }

        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, fragment); }
    }

    /// The fragments gone, spent or not: the axe no longer glows.
    @spell("spell_wrath_item_soul_fragment") @spellIds(Shadowmourne.fragment)
    struct SoulFragment
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            it.removeAura(e.target, Shadowmourne.glow);
            it.removeAura(e.target, Shadowmourne.brightGlow);
        }
    }

    /// Chaos Bane: its damage "split between all enemy targets" it strikes.
    @spell("spell_wrath_item_chaos_bane") @spellIds(Shadowmourne.chaosBane)
    struct ChaosBane
    {
        void on(ref SpellContext it, const ref EffectDamage e)
        {
            if (e.targets > 1)
                it.setAmount(e.value / cast(int) e.targets);
        }
    }
}
