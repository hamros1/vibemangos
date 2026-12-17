/**
 * 3.3.5a's trinkets, weapons and set pieces whose equip aura procs something its data does not say: the tooltip of
 * each (Spell.dbc) gives what it does, the world database's `spell_proc` how often. Spells alike share a table.
 */
module dmangos.content.itemprocs_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.content.itemprocs;
import dmangos.scripting;

static if (isWotlk)
{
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
