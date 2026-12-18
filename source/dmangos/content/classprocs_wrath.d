/**
 * 3.3.5a's talents and class spells that the data leaves to the server: an aura whose trigger is a dummy, or which
 * stands for others (their tooltips, Spell.dbc).
 */
module dmangos.content.classprocs_wrath;

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.content.itemprocs : isBelow, percentOf;
    import dmangos.content.setbonuses : isBear;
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

    /// Guarded by the Light: "to refresh the duration of your Divine Plea when you hit an enemy" (its trigger a placeholder).
    @spell("spell_wrath_paladin_guarded_by_the_light") @spellIds(53_583, 53_585)
    struct GuardedByTheLight
    {
        enum uint divinePlea = 54_428;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect == 2)
                it.refreshAura(e.target, divinePlea);
            it.refuse();
        }
    }

    /// Scent of Blood: "The next successful melee attack will generate 10 runic power" (50422), a stack each.
    @spell("spell_wrath_deathknight_scent_of_blood") @spellIds(50_421)
    struct ScentOfBlood
    {
        enum uint power = 50_422;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            it.castProc(power, e.target);
            const stacks = it.auraStacks(e.target, it.spellId);
            it.setAuraStacks(e.target, it.spellId, stacks > 1 ? stacks - 1 : 0);
        }
    }

    /// Savage Defense: "Each time you deal a critical strike while in Bear Form or Dire Bear Form, you gain Savage Defense,
    /// reducing the damage taken from the next physical attack that strikes you by $62600s1% of your attack power" (62606).
    @spell("spell_wrath_druid_savage_defense") @spellIds(62_600)
    struct SavageDefense
    {
        enum uint guard = 62_606;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.critical || !isBear(it, e.target))
                return it.refuse();
            it.castProc(guard, e.target, it.attackPower(e.target) * e.amount / 100);
        }
    }

    /// The death knight's: "Whenever all your runes are on cooldown" (the set's, the data's spell); Blade Barrier:
    /// "Whenever your Blood Runes are on cooldown", both (ditto).
    @spell("spell_wrath_deathknight_runes_cooling")
    @spellIds(70_656, 49_182, 49_500, 49_501, 55_225, 55_226)
    struct RunesCooling
    {
        enum uint allRunes = 70_656, all = 0b111111, blood = 0b11;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (it.readyRunes(e.target) & (it.spellId == allRunes ? all : blood))
                it.refuse();
        }
    }

    /**
     * Improved Leader of the Pack: "causes affected targets to heal themselves for $s1% of their total health when they
     * critically hit with a melee or ranged attack. The healing effect cannot occur more than once every 6 sec. In
     * addition, you gain $s2% of your maximum mana when you benefit from this heal": the aura's dummy, on whoever has it,
     * by its druid's talent while the druid is here.
     */
    @spell("spell_wrath_druid_leader_of_the_pack") @spellIds(24_932)
    struct LeaderOfThePack
    {
        enum uint heal = 34_299, mana = 68_285;
        static immutable uint[2] talent = [34_300, 34_297]; // (the higher rank first)

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect == 1 && e.critical && !it.waiting(e.target, it.spellId))
                foreach (rank; talent)
                    if (const percent = it.knownAmount(e.caster, rank, 0))
                    {
                        it.startWait(e.target, it.spellId, 6000);
                        it.castProc(heal, e.target, percentOf(it.maxHealth(e.target), percent));
                        if (e.caster == e.target)
                            it.castProc(mana, e.target, percentOf(most(it, e.target), it.knownAmount(e.caster, rank, 1)));
                        return;
                    }
            it.refuse();
        }

        private static uint most(ref SpellContext it, EntityRef who)
        {
            const mana = it.maxPower(who, Power.mana);
            return mana > 0 ? mana : 0;
        }
    }

    /// Vampiric Embrace: "causing you to be healed for $15286s1% and other party members to be healed for $/5;15286s1% of any
    /// single-target Shadow spell damage you deal" (15290: its first amount the party's, its second the priest's).
    @spell("spell_wrath_priest_vampiric_embrace") @spellIds(15_286)
    struct VampiricEmbrace
    {
        enum uint heal = 15_290, shadow = 1 << 5;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.damage || e.schoolMask != shadow || !it.spellIs(e.spell, SpellTrait.atOneEnemy))
                return it.refuse();
            it.consume();
            const own = percentOf(e.damage, e.amount);
            it.castCustom(e.target, heal, e.target, [own / 5, own, 0], 0b11);
        }
    }

    /// Sudden Doom: "Your Blood Strikes and Heart Strikes have a $h% chance to launch a free Death Coil at your target": the
    /// highest rank known.
    @spell("spell_wrath_deathknight_sudden_doom") @spellIds(49_018, 49_529, 49_530)
    struct SuddenDoom
    {
        enum uint deathKnight = 15, deathCoil = 47_541, startingCoil = 52_375;
        enum ulong bloodStrike = 0x40_0000, heartStrike = 0x100_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            auto coil = it.highestKnown(e.target, deathCoil);
            if (!coil)
                coil = it.highestKnown(e.target, startingCoil);
            if (!coil || !e.by || !e.damage || e.family != deathKnight || !(e.familyFlags & (bloodStrike | heartStrike)))
                return it.refuse();
            it.castProc(coil, e.by);
        }
    }

    /**
     * Eclipse: "When you critically hit with Starfire, you have a $h1% chance of increasing damage done by Wrath ... When
     * you critically hit with Wrath, you have a ${$h*0.6}% chance of increasing your critical strike chance with Starfire
     * ... each has a separate $s1 sec cooldown. Both effects cannot occur simultaneously" (its two dummies: one proc).
     */
    @spell("spell_wrath_druid_eclipse") @spellIds(48_516, 48_521, 48_525)
    struct Eclipse
    {
        enum uint solar = 48_517, lunar = 48_518, druid = 7;
        enum ulong wrath = 0x1, starfire = 0x4;
        enum ofWrath = 60; // (percent of the chance)

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const byStarfire = (e.familyFlags & starfire) != 0;
            const buff = byStarfire ? solar : lunar;
            if (e.effect != 0 || !e.critical || e.family != druid || !(e.familyFlags & (wrath | starfire))
                    || it.waiting(e.target, buff) || it.hasAura(e.target, solar) || it.hasAura(e.target, lunar)
                    || (!byStarfire && it.random(100) >= ofWrath))
                return it.refuse();
            it.startWait(e.target, buff, e.amount * 1000);
            it.castProc(buff, e.target);
        }
    }

    /**
     * Sacred Shield: "Each time the target takes damage they gain a Sacred Shield, absorbing $58597s1 damage ... They cannot
     * gain this effect more than once every $s2 sec" (six; with the Aegis Regalia "every $s1 sec instead"): by its paladin
     * while it is here (its spell power the paladin's).
     */
    @spell("spell_wrath_paladin_sacred_shield") @spellIds(53_601)
    struct SacredShield
    {
        enum uint absorb = 58_597, aegis = 64_895;
        enum everySeconds = 6;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect != 0 || !e.damage || it.waiting(e.target, it.spellId))
                return it.refuse();
            const sooner = it.auraAmount(e.caster, aegis);
            it.startWait(e.target, it.spellId, (sooner > 0 ? sooner : everySeconds) * 1000);
            it.consume();
            if (it.castBy(e.caster, absorb, e.target) == ActionResult.notHere)
                it.castProc(absorb, e.target);
        }
    }

    /**
     * Misdirection, Tricks of the Trade: "The threat caused by your next damaging attack and all actions taken for $35079d
     * [$57933d] afterwards will be transferred to the target. In addition [Tricks], all damage caused by the target is
     * increased by $57933s1%": the follow-up on this player (`SpellEffects.threatRedirect` reads it), the ally's bonus.
     */
    @spell("spell_wrath_threat_redirected") @spellIds(34_477, 57_934)
    struct ThreatRedirected
    {
        enum uint misdirection = 34_477, tricksOfTheTrade = 57_934, misdirected = 35_079, tricked = 59_628,
            tricksBonus = 57_933;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (!e.damage)
                return it.refuse();
            const tricks = it.spellId == tricksOfTheTrade;
            const ally = it.threatAlly(e.target);
            it.castProc(tricks ? tricked : misdirected, e.target);
            if (tricks && ally)
                it.castProc(tricksBonus, ally);
        }
    }

    /// Cut to the Chase: "Your Eviscerate and Envenom abilities have a $h% chance to refresh your Slice and Dice duration to
    /// its 5 combo point maximum".
    @spell("spell_wrath_rogue_cut_to_the_chase") @spellIds(51_664, 51_665, 51_667, 51_668, 51_669)
    struct CutToTheChase
    {
        enum uint rogue = 8;
        enum ulong eviscerate = 0x2_0000, envenom = 0x8_0000_0000, sliceAndDice = 0x4_0000;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.family != rogue || !(e.familyFlags & (eviscerate | envenom)))
                return it.refuse();
            it.consume();
            it.refreshLongest(e.target, rogue, sliceAndDice);
        }
    }

    /// Burnout: "your non-periodic spell criticals cost an additional $s2% of the spell's cost".
    @spell("spell_wrath_mage_burnout") @spellIds(44_449, 44_469, 44_470, 44_471, 44_472)
    struct Burnout
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.effect != 1 || !e.critical || !e.spell || !it.spellIs(e.spell, SpellTrait.costsMana)
                    || !it.spellIs(e.spell, SpellTrait.direct))
                return it.refuse();
            it.consume();
            const extra = it.costOf(e.target, e.spell) * e.amount / 100, left = it.power(e.target, Power.mana);
            if (extra > 0 && left > 0)
                it.setPower(e.target, Power.mana, left > extra ? left - extra : 0);
        }
    }

    /// Prey on the Weak: "Your critical strike damage is increased by $s1% when the target has less health than you (as a
    /// percentage of total health)": 58670 while that holds of whom the rogue has selected, asked every other second.
    @spell("spell_wrath_rogue_prey_on_the_weak") @spellIds(51_685, 51_686, 51_687, 51_688, 51_689)
    struct PreyOnTheWeak
    {
        enum uint bonus = 58_670;

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            const prey = it.victimOf(e.target);
            const weaker = it.alive(prey) && cast(long) it.health(prey) * it.maxHealth(e.target)
                < cast(long) it.health(e.target) * it.maxHealth(prey);
            if (!weaker)
                it.removeAura(e.target, bonus);
            else if (!it.hasAura(e.target, bonus))
                it.castCustom(e.target, bonus, e.target, [e.amount, 0, 0]);
        }
    }

    /// The Pendant of the Violet Eye: "Abilities with no mana cost will not trigger this trinket" (else the data's).
    @spell("spell_wrath_item_violet_eye") @spellIds(29_601)
    struct VioletEye
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            enum uint insight = 35_095;
            if (!it.spellIs(e.spell, SpellTrait.costs))
                return it.refuse();
            it.castProc(insight, e.target);
        }
    }

    /**
     * Lock and Load: "a $s1% chance when you trap a target with Freezing Trap, Freezing Arrow or Frost Trap and a $s2% chance
     * when you deal periodic damage with your Immolation Trap, Explosive Trap or Black Arrow ... This effect has a $56342s3
     * sec cooldown" (the data's spell; its proc chance 100).
     */
    @spell("spell_wrath_hunter_lock_and_load") @spellIds(56_342, 56_343, 56_344)
    struct LockAndLoad
    {
        enum uint hunter = 9;
        enum ulong freezing = 0x8 | 0x10; // Freezing Trap's and Freezing Arrow's effects, Frost Trap's aura
        enum ulong burning = 0x4 | 0x0800_0000_0000_0000; // Explosive Trap's effect, Black Arrow
        enum uint burning3 = 0x2_0000; // Immolation Trap's effect (the third word)

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            const its = e.trap ? (e.familyFlags & freezing) != 0
                : (e.familyFlags & burning) != 0 || (e.familyFlags3 & burning3) != 0;
            if (e.effect != 0 || e.family != hunter || !its)
                it.refuse();
        }
    }

    /// Fingers of Frost: "Gives your Chill effects a $s1% chance": the spells that slow with frost.
    @spell("spell_wrath_mage_fingers_of_frost") @spellIds(44_543, 44_545)
    struct FingersOfFrost
    {
        enum uint frost = 1 << 4;

        void on(ref SpellContext it, const ref AuraProcced e)
        {
            if (e.schoolMask != frost || !it.spellIs(e.spell, SpellTrait.slows))
                it.refuse();
        }
    }

    /// Burning Determination: "When Interrupted or Silenced you have a $h% chance to become immune to the next" (the data's).
    @spell("spell_wrath_mage_burning_determination") @spellIds(54_747, 54_749)
    struct BurningDetermination
    {
        void on(ref SpellContext it, const ref AuraProcced e)
        {
            enum uint immunity = 54_748;
            if (!e.hit || !it.spellIs(e.spell, SpellTrait.silences))
                return it.refuse();
            it.castProc(immunity, e.target);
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
