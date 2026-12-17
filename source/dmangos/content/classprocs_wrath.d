/**
 * 3.3.5a's talents and class spells that the data leaves to the server: an aura whose trigger is a dummy, or which
 * stands for others (their tooltips, Spell.dbc).
 */
module dmangos.content.classprocs_wrath;

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.content.itemprocs : isBelow, percentOf;
    import dmangos.scripting;

    /// Combustion: "causes each of your Fire damage spell hits to increase your critical strike chance with Fire damage
    /// spells by $28682s1%. This effect lasts until you have caused 3 non-periodic critical strikes".
    @spell("spell_wrath_mage_combustion") @spellIds(11_129)
    struct Combustion
    {
        enum uint critical = 28_682;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.critical)
                return it.consume(); // (one of its three; the last takes the bonus with it: `AuraEnded`)
            it.castSpell(e.target, critical, e.target);
            it.refuse();
        }

        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, critical); }
    }

    /// Nether Protection: "After being hit with a spell ... reducing all damage by that spell school".
    @spell("spell_wrath_warlock_nether_protection") @spellIds(30_299, 30_301, 30_302)
    struct NetherProtection
    {
        static immutable uint[2][] shields = [[2, 54_370], [4, 54_371], [8, 54_375], [16, 54_372], [32, 54_374],
            [64, 54_373]];

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            foreach (ref shield; shields)
                if (e.schoolMask & shield[0])
                {
                    it.consume();
                    it.castSpell(e.target, shield[1], e.target);
                    return;
                }
            it.refuse();
        }
    }

    /// Nature's Guardian: "Whenever a damaging attack brings you below $s2% health, your maximum health is increased by
    /// $s1% for $31616d and your threat level towards the attacker is reduced" (by a tenth: upstream only).
    @spell("spell_wrath_shaman_natures_guardian") @spellIds(30_881, 30_883, 30_884, 30_885, 30_886)
    struct NaturesGuardian
    {
        enum uint health = 31_616;
        enum below = 30, calmer = -10;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.damage || !isBelow(it, e.target, below) || it.health(e.target) == 0)
                return it.refuse();
            it.consume();
            it.castCustom(e.target, health, e.target, [percentOf(it.maxHealth(e.target), e.amount), 0, 0]);
            if (e.by)
                it.modifyThreat(e.by, e.target, calmer);
        }
    }

    /// A Death Knight's gargoyle "bombards the target with Nature damage" (49206's tooltip) from the air: Gargoyle
    /// Strike, one after another.
    @creature("npc_wrath_ebon_gargoyle")
    struct EbonGargoyle
    {
        enum uint strike = 51_963;
        static immutable Ability[] abilities = [
            { label: "gargoyleStrike", spell: strike, aim: Aim.victim, first: span(500), every: span(1000) },
        ];
        Abilities!abilities casts;

        void on(ref CreatureContext me, const ref Spawned e) { me.rangedMode(on: true, 20); }
    }
}
