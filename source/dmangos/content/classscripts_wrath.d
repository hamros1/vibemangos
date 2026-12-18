/// 3.3.5a's class spells whose glyph, talent or set puts a second aura beside theirs for as long as they last, by the
/// tooltip of that aura (Spell.dbc).
module dmangos.content.classscripts_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint familyWarrior = 4;

    /// Heroic Fury: "Removes any Immobilization effects and refreshes the cooldown of your Intercept ability."
    @spell("spell_wrath_class_heroic_fury") @spellIds(60_970)
    struct HeroicFury
    {
        enum ulong intercept = 0x4000_0000;

        void on(ref SpellContext it, const ref SpellCast e) { it.resetCooldownsOf(e.caster, familyWarrior, intercept); }
    }

    /// The death knight's set: "Anti-magic shell also grants you $64748s1% reduction to physical damage taken."
    @spell("spell_wrath_class_anti_magic_shell") @spellIds(48_707)
    struct AntiMagicShell
    {
        enum uint set = 64_745, guard = 64_748;

        void on(ref SpellContext it, const ref AuraApplied e) { beside!(set, guard)(it, e); }
        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, guard); }
    }

    /// The warrior's set: "Shield Block also grants you $64934s1% reduction to magical damage taken."
    @spell("spell_wrath_class_shield_block") @spellIds(2565)
    struct ShieldBlock
    {
        enum uint set = 64_936, guard = 64_934;

        void on(ref SpellContext it, const ref AuraApplied e) { beside!(set, guard)(it, e); }
        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, guard); }
    }

    /// Glyph of Blurred Speed: "Enables you to walk on water while your Sprint ability is active."
    @spell("spell_wrath_class_sprint") @spellIds(2983, 8696, 11_305)
    struct Sprint
    {
        enum uint glyph = 58_039, onWater = 61_922;

        void on(ref SpellContext it, const ref AuraApplied e) { beside!(glyph, onWater)(it, e); }
        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, onWater); }
    }

    /// The feral druid's set: "Your Enrage ability no longer decreases your armor and instead decreases all damage taken by
    /// $70725s1%" (the armor: `Character`'s stats).
    @spell("spell_wrath_class_enrage") @spellIds(5229)
    struct Enrage
    {
        enum uint set = 70_726, defense = 70_725;

        void on(ref SpellContext it, const ref AuraApplied e) { beside!(set, defense)(it, e); }
        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, defense); }
    }

    /// The warrior's set: "Your Bloodrage ability ... now causes you to absorb damage equal to $s2% of your maximum health."
    @spell("spell_wrath_class_bloodrage") @spellIds(2687)
    struct Bloodrage
    {
        enum uint set = 70_844, stoicism = 70_845;
        enum percent = 20;

        void on(ref SpellContext it, const ref SpellCast e)
        {
            if (it.hasAura(e.caster, set))
                it.castCustom(e.caster, stoicism, e.caster, [cast(int)(it.maxHealth(e.caster) * percent / 100), 0, 0]);
        }
    }

    /// Improved Health Funnel: "your summoned Demon takes $60955s1% less damage while under the effect of your Health Funnel."
    @spell("spell_wrath_class_health_funnel")
    @spellIds(755, 3698, 3699, 3700, 11_693, 11_694, 11_695, 27_259, 47_856)
    struct HealthFunnel
    {
        static immutable uint[2] talent = [18_703, 18_704], guard = [60_955, 60_956];

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect != 0 || e.target == e.caster)
                return;
            foreach (rank, known; talent)
                if (it.hasAura(e.caster, known))
                    it.castSpell(e.target, guard[rank], e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect == 0)
                foreach (aura; guard)
                    it.removeAura(e.target, aura);
        }
    }

    /**
     * What gives 3% less damage taken by a dummy of its own (68066 does it, one for all, and Vigilance's:
     * `ClassRules.wotlkAuraChanged`): Blessing of Sanctuary, "and increasing strength and stamina by $s2%" (67480),
     * Renewed Hope.
     */
    @spell("spell_wrath_class_less_damage") @spellIds(20_911, 25_899, 63_944)
    struct LessDamage
    {
        enum uint guard = 68_066, sanctuaryStats = 67_480, renewedHope = 63_944;
        static immutable uint[4] givers = [20_911, 25_899, 63_944, 50_720];

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect != 0)
                return;
            if (!it.hasAura(e.target, guard))
                it.castSpell(e.target, guard, e.target);
            if (it.spellId != renewedHope)
                it.castSpell(e.target, sanctuaryStats, e.target);
        }

        /// Blessing of Sanctuary: "when the target blocks, parries, or dodges a melee attack the target will gain
        /// $57319s1% of maximum displayed mana" (57319).
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            enum uint sanctuaryMana = 57_319;
            if (it.spellId == renewedHope)
                return;
            if (!e.avoided)
                return it.refuse();
            it.castProc(sanctuaryMana, e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect != 0)
                return;
            bool given, blessed;
            foreach (giver; givers)
                if (it.hasAura(e.target, giver))
                {
                    given = true;
                    blessed |= giver == givers[0] || giver == givers[1];
                }
            if (!given)
                it.removeAura(e.target, guard);
            if (!blessed)
                it.removeAura(e.target, sanctuaryStats);
        }
    }

    /// `second` beside the aura that went on, if its bearer has `worn` (a glyph, a set).
    private void beside(uint worn, uint second)(ref SpellContext it, const ref AuraApplied e)
    {
        if (it.hasAura(e.target, worn) && !it.hasAura(e.target, second))
            it.castSpell(e.target, second, e.target);
    }
}
