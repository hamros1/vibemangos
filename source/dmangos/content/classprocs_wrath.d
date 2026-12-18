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

    /// Glyph of Corruption: "Your Corruption spell has a 4% chance to cause you to enter a Shadow Trance state" (17941).
    @spell("spell_wrath_warlock_glyph_of_corruption") @spellIds(56_218)
    struct GlyphOfCorruption
    {
        enum uint shadowTrance = 17_941;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.castProc(shadowTrance, e.target);
        }
    }

    /// Vendetta: "Heals you for up to $s1% of your maximum health whenever you kill a target that yields experience or
    /// honor" (its proc: such a kill; the heal 50181).
    @spell("spell_wrath_deathknight_vendetta") @spellIds(49_015, 50_154, 55_136)
    struct Vendetta
    {
        enum uint heal = 50_181;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.castProc(heal, e.target, percentOf(it.maxHealth(e.target), e.amount));
        }
    }

    /// Butchery: "Whenever you kill an enemy that grants experience or honor, you generate up to 10 runic power" (its
    /// dummy's amount, in tenths: 50163; its second effect, the regeneration, is the data's).
    @spell("spell_wrath_deathknight_butchery") @spellIds(48_979, 49_483)
    struct Butchery
    {
        enum uint power = 50_163;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect != 0)
                return;
            it.castProc(power, e.target, e.amount);
        }
    }

    /// Living Seed: "When you critically heal your target with Swiftmend, Regrowth, Nourish or Healing Touch spell you
    /// have a $h% chance to plant a Living Seed on the target for $s1% of the amount healed" (48504; its dummy names no
    /// class mask: the four by their flags). The seed blooms when its bearer is next struck (48503, for what it holds).
    @spell("spell_wrath_druid_living_seed") @spellIds(48_496, 48_499, 48_500)
    struct LivingSeed
    {
        enum uint seed = 48_504, druid = 7;
        enum ulong healingTouch = 0x20, regrowth = 0x40, swiftmend = 0x2_0000_0000, nourish = 0x200_0000_0000_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.critical || !e.damage || !e.by || e.family != druid
                    || !(e.familyFlags & (healingTouch | regrowth | swiftmend | nourish)))
                return it.refuse();
            it.castProc(seed, e.by, percentOf(e.damage, e.amount));
        }
    }

    /// ditto, the seed's bloom: its bearer healed for the amount it holds (48503).
    @spell("spell_wrath_druid_living_seed_bloom") @spellIds(48_504)
    struct LivingSeedBloom
    {
        enum uint bloom = 48_503;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.castProc(bloom, e.target, e.amount);
        }
    }

    /// Gag Order: "Gives your Shield Bash and Heroic Throw abilities a $h% chance to silence the target for $18498d" (its
    /// dummy's trigger, 18498).
    @spell("spell_wrath_warrior_gag_order") @spellIds(12_311, 12_958)
    struct GagOrder
    {
        enum uint silenced = 18_498, warrior = 4;
        enum ulong shieldBash = 0x800, heroicThrow = 0x1_0000_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect != 0)
                return;
            if (!e.by || e.family != warrior || !(e.familyFlags & (shieldBash | heroicThrow)))
                return it.refuse();
            it.castProc(silenced, e.by);
        }
    }

    /// Judgements of the Wise: "Your damaging Judgement spells have a $h% chance to grant the Replenishment effect ... and
    /// to immediately grant you $31930s1% of your base mana".
    @spell("spell_wrath_paladin_judgements_of_the_wise") @spellIds(31_876, 31_877, 31_878)
    struct JudgementsOfTheWise
    {
        enum uint mana = 31_930, paladin = 10;
        enum ulong judgement = 0x80_0000;
        enum percent = 25; // ($31930s1)

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.damage || e.family != paladin || !(e.familyFlags & judgement))
                return it.refuse();
            it.replenish(e.target);
            it.castProc(mana, e.target, percentOf(it.baseMana(e.target), percent));
        }
    }

    /// Divine Aegis: "Critical heals create a protective shield on the target, absorbing $s1% of the amount healed"
    /// (47753), more with Velen's Regalia (67202: "increases the effectiveness of your Divine Aegis ... by $s1%").
    @spell("spell_wrath_priest_divine_aegis") @spellIds(47_509, 47_511, 47_515)
    struct DivineAegis
    {
        enum uint aegis = 47_753, velens = 67_202;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.critical || !e.damage || !e.by)
                return it.refuse();
            it.castProc(aegis, e.by, percentOf(percentOf(e.damage, e.amount), 100 + it.auraAmount(e.target, velens)));
        }
    }

    /// Righteous Vengeance: "When your Judgement, Crusader Strike and Divine Storm spells deal a critical strike, your
    /// target will take $s1% additional damage over $61840d": 8 seconds of 2, the share split among its ticks.
    @spell("spell_wrath_paladin_righteous_vengeance") @spellIds(53_380, 53_381, 53_382)
    struct RighteousVengeance
    {
        enum uint vengeance = 61_840, paladin = 10;
        enum ulong judgement = 0x80_0000, crusaderStrike = 0x8000_0000_0000, divineStorm = 0x2_0000_0000_0000;
        enum ticks = 4;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.critical || !e.damage || !e.by || e.family != paladin
                    || !(e.familyFlags & (judgement | crusaderStrike | divineStorm)))
                return it.refuse();
            it.castProc(vengeance, e.by, percentOf(e.damage, e.amount) / ticks);
        }
    }

    /// Damage Shield: "Whenever you take damage from or block a melee attack you cause damage equal to $s1% of your block
    /// value" (59653).
    @spell("spell_wrath_warrior_damage_shield") @spellIds(58_872, 58_874)
    struct DamageShield
    {
        enum uint strike = 59_653;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const block = it.blockValue(e.target);
            if (!e.by || e.by == e.target || !block)
                return it.refuse();
            it.castProc(strike, e.by, percentOf(block, e.amount));
        }
    }

    /// Hunting Party: "your Arcane Shot, Explosive Shot and Steady Shot critical strikes have a $h% chance to grant up to
    /// 10 party or raid members mana regeneration ..." (Replenishment; its second effect, the agility, is the data's).
    @spell("spell_wrath_hunter_hunting_party") @spellIds(53_290, 53_291, 53_292)
    struct HuntingParty
    {
        enum uint hunter = 9, explosiveBlast = 0x200; // (Explosive Shot's strikes', 53352: the third word)
        enum ulong arcaneShot = 0x800, steadyShot = 0x1_0000_0000, explosiveShot = 0x8000_0000_0000_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect != 0)
                return;
            if (!e.critical || e.family != hunter || (!(e.familyFlags & (arcaneShot | steadyShot | explosiveShot))
                    && !(e.familyFlags3 & explosiveBlast)))
                return it.refuse();
            it.consume();
            it.replenish(e.target);
        }
    }

    /// Deadly Brew: "When you apply Instant, Wound or Mind-Numbing poison to a target, you have a $h% chance to apply
    /// Crippling poison" (3409, the poison's own; the three by the talent's class mask).
    @spell("spell_wrath_rogue_deadly_brew") @spellIds(51_625, 51_626)
    struct DeadlyBrew
    {
        enum uint crippling = 3409, rogue = 8;
        enum ulong poisons = 0x10_1001_e000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.by || e.family != rogue || !(e.familyFlags & poisons))
                return it.refuse();
            it.castProc(crippling, e.by);
        }
    }

    /// Sword and Board: "refreshing the cooldown of your Shield Slam ability and reducing its cost" (50227, the data's).
    @spell("spell_wrath_warrior_sword_and_board") @spellIds(46_951, 46_952, 46_953)
    struct SwordAndBoard
    {
        enum uint warrior = 4;
        enum ulong shieldSlam = 0x200_0000_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect == 0)
                it.resetCooldownsOf(e.target, warrior, shieldSlam);
        }
    }

    /// Rime: "to reset the cooldown on Howling Blast and cause your next Howling Blast to consume no runes" (59052, the
    /// data's).
    @spell("spell_wrath_deathknight_rime") @spellIds(49_188, 56_822, 59_057)
    struct Rime
    {
        enum uint deathKnight = 15;
        enum ulong howlingBlast = 0x2_0000_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect == 1)
                it.resetCooldownsOf(e.target, deathKnight, howlingBlast);
        }
    }

    /// Infusion of Light: "Your Holy Shock critical hits reduce the cast time of your next Flash of Light" (the data's).
    @spell("spell_wrath_paladin_infusion_of_light") @spellIds(53_569, 53_576)
    struct InfusionOfLight
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.critical)
                it.refuse();
        }
    }

    /// Acclimation: "When you are hit by a spell, you have a $h% chance to boost your resistance to that type of magic".
    @spell("spell_wrath_deathknight_acclimation") @spellIds(49_200, 50_151, 50_152)
    struct Acclimation
    {
        /// Each school's resistance, by its bit (`AuraProcced.schoolMask`).
        static immutable uint[2][] resistances = [[2, 50_490], [4, 50_362], [8, 50_488], [16, 50_485], [32, 50_489],
            [64, 50_486]];

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            foreach (ref r; resistances)
                if (e.schoolMask == r[0])
                    return it.castProc(r[1], e.target);
            it.refuse();
        }
    }

    /// A shaman's relic: "Each time you use your Lava Lash ability" (67391, the data's).
    @spell("spell_wrath_item_lava_lash_relic") @spellIds(67_392)
    struct LavaLashRelic
    {
        enum uint lavaLash = 60_103;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.spell != lavaLash)
                it.refuse();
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
