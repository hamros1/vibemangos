/// Bronjahm's soul fragments and the Devourer's reflected damage and rotating beam.
module dmangos.content.forgeofsouls_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    private enum uint fragment = 36_535, storm = 68_872, soul = 68_839, reflect = 69_051;
    private enum uint mirrorDamage = 69_034, well = 68_820, sweep = 68_873;
    private enum Tag bringSoul = tag!"forge_of_souls.make_fragment";
    private immutable Location eye = Location(5280.67, 2506.01, 686.18, 3.14);

    immutable SpellRule[] spellRules = [SpellRule(68_921, areaSeenFromCenter: true),
        SpellRule(69_049, areaSeenFromCenter: true), SpellRule(storm, pulsesOnCreature: true),
        SpellRule(68_939, pulsesOnCreature: true),
        SpellRule(68_870, pulsesOnCreature: true), SpellRule(well, explicitTargetEffects: 3),
        SpellRule(mirrorDamage, explicitTargetEffects: 1), SpellRule(reflect, explicitTargetEffects: 3)];

    @creature("npc_wrath_bronjahm")
    struct Bronjahm
    {
        enum uint soulPower = 12_752; // the criterion: four fragments alive at his death
        enum Step : ubyte { bane, bolt, corrupt, fear, center, collect }
        Schedule!Step steps;
        EntityRef[] fragments;
        bool stirring;

        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(69_008, triggered: true); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.removeAura(me.self, 69_008);
            steps.every(Step.bane, 7.seconds, 12.seconds);
            steps.every(Step.bolt, 3.seconds, 4.seconds);
            steps.every(Step.corrupt, 12.seconds, 24.seconds);
            steps.every(Step.collect, 500.msecs);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != bringSoul || stirring || !e.value || !me.inCombat)
                return;
            Location at;
            if (me.locationOf(EntityRef(cast(uint)e.value), at))
                if (const shade = me.summon(fragment, at, 32_000))
                    fragments ~= shade;
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (stirring || !e.after || !e.crossed(30))
                return;
            stirring = true;
            me.interrupt();
            me.combatMovement(on: false);
            me.melee(on: false);
            me.sayText(38_488); // "The vortex of the harvested calls to you!"
            me.castSelf(68_988, triggered: true);
            me.teleport(eye);
            steps.cancel(Step.corrupt);
            steps.after(Step.center, 1500.msecs);
            steps.every(Step.fear, 6.seconds, 11.seconds);
        }

        private void collect(ref CreatureContext me)
        {
            uint living;
            scope (exit) me.signalDungeon(living >= 4 ? featHolds : featLost, soulPower);
            foreach (ref shade; fragments)
            {
                Location at;
                if (!shade || !me.alive(shade) || !me.locationOf(shade, at))
                    continue;
                if (at.distanceSq2d(me.location) <= 16)
                {
                    const maximum = me.maxHealth();
                    const healed = me.healthOf(me.self) + maximum / 10;
                    me.setOwnHealth(healed < maximum ? healed : maximum);
                    me.castSpell(68_861, shade, triggered: true);
                    const spent = shade;
                    shade = EntityRef.init;
                    me.despawn(spent);
                }
                else
                {
                    ++living;
                    me.moveCreature(shade, me.location, 1);
                }
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bane: me.castSelf(me.heroic ? 69_050 : 68_793); break;
            case Step.bolt:
                if (stirring || !me.inMeleeReach(me.victim))
                    me.castSpell(70_043);
                break;
            case Step.corrupt:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.sayText(38_489); // "I will sever your soul from your body!"
                    me.castSpell(soul, target);
                }
                break;
            case Step.fear:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(68_950, target);
                break;
            case Step.center:
                me.castSelf(68_870, triggered: true);
                me.castSelf(storm, triggered: true);
                break;
            case Step.collect: collect(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (shade; fragments)
                if (shade)
                    me.despawn(shade);
            fragments = null;
            stirring = false;
            me.removeAura(me.self, storm);
            me.removeAura(me.self, 68_870);
            me.melee(on: true);
            me.combatMovement(on: true);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            me.castSelf(69_008, triggered: true);
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_corrupted_soul_fragment")
    struct SoulFragment
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(68_862, triggered: true);
        }
    }

    @spell("spell_wrath_bronjahm_corrupt_soul") @spellIds(soul)
    struct CorruptSoul
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.expired && e.effect == 0 && spell.health(e.target))
                spell.signal(e.caster, bringSoul, cast(int)e.target.guid);
        }
    }

    @spell("spell_wrath_bronjahm_magic_bane") @spellIds(68_793, 69_050)
    struct MagicBane
    {
        void on(ref SpellContext spell, const ref EffectDamage e)
        {
            const mana = spell.maxPower(e.target, Power.mana);
            if (mana > 0)
            {
                const damage = mana / 2 + e.value;
                const cap = spell.heroic ? 15_000 : 10_000;
                spell.setAmount(damage < cap ? damage : cap);
            }
        }
    }

    @spell("spell_wrath_bronjahm_soulstorm") @spellIds(68_921, 69_049)
    struct Soulstorm
    {
        void on(ref SpellContext spell, const ref EffectDamage e)
        {
            if (spell.location(e.caster).distanceSq2d(spell.location(e.target)) < 100)
                spell.setAmount(0);
        }
    }

    @spell("spell_wrath_bronjahm_soulstorm_visual") @spellIds(68_870)
    struct SoulstormVisual
    {
        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            enum uint[8] rings = [68_904, 68_886, 68_905, 68_896, 68_906, 68_897, 68_907, 68_898];
            if (e.effect == 0)
                spell.castSpell(e.caster, rings[e.tick % rings.length], e.target);
        }
    }

    @creature("npc_wrath_devourer_of_souls")
    struct Devourer
    {
        enum uint threeFaced = 12_976; // the criterion: no Phantom Blast cast to its end
        enum Step : ubyte { blast, mirror, unlink, abyss, unleash, calm, wail, beam }
        Schedule!Step steps;
        EntityRef twin;
        float heading, rotation;
        ubyte sweeps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, threeFaced);
            rotations();
            steps.after(Step.wail, 60.seconds);
        }

        private void rotations()
        {
            steps.every(Step.blast, 6.seconds, 7.seconds);
            steps.every(Step.mirror, 9.seconds, 20.seconds);
            steps.every(Step.abyss, 14.seconds, 18.seconds);
            steps.every(Step.unleash, 21.seconds, 30.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (twin && e.amount && me.alive(twin))
                me.castCustom(me.self, mirrorDamage, twin, [cast(int)(e.amount * 45 / 100), 0, 0]);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == 68_982 || e.spell == 70_322)
                me.signalDungeon(featLost, threeFaced);
        }

        private void unlink(ref CreatureContext me)
        {
            if (twin)
                me.removeAura(twin, reflect);
            twin = EntityRef.init;
        }

        private void wail(ref CreatureContext me)
        {
            steps.clear();
            unlink(me);
            sweeps = 15;
            me.interrupt();
            me.holdFacing(on: true);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.display(30_150);
            me.sayText(38_020); // "Stare into the abyss, and see your end!"
            me.sayText(36_658); // "%s begins to cast Wailing Souls!"
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
                me.face(target);
            heading = me.location.orientation;
            rotation = me.random(2) ? 0.10472f : -0.10472f;
            me.castSelf(68_912, triggered: true);
            me.castSelf(68_875, triggered: true);
            steps.every(Step.beam, 3.seconds, 1.seconds);
        }

        private void calm(ref CreatureContext me)
        {
            me.display(30_148);
            me.removeAura(me.self, 68_875);
            me.holdFacing(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.blast: me.castSpell(me.heroic ? 70_322 : 68_982); break;
            case Step.mirror:
                unlink(me);
                twin = me.selectTarget(Pick.random, PickFilter.player);
                if (twin)
                {
                    me.sayText(37_368); // "%s casts Mirrored Soul!"
                    me.castSpell(reflect, twin, triggered: true);
                    steps.after(Step.unlink, 8.seconds);
                }
                break;
            case Step.unlink: unlink(me); break;
            case Step.abyss:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(well, target);
                break;
            case Step.unleash:
                me.display(30_149);
                me.sayText(38_019); // "SUFFERING! ANGUISH! CHAOS! RISE AND FEED!"
                me.sayText(36_659); // "%s begins to Unleash Souls!"
                me.castSelf(68_939);
                steps.after(Step.calm, 5.seconds);
                break;
            case Step.calm: calm(me); break;
            case Step.wail: wail(me); break;
            case Step.beam:
                heading += rotation;
                me.faceAngle(heading);
                me.castSelf(me.heroic ? 70_324 : sweep, triggered: true);
                if (!--sweeps)
                {
                    steps.cancel(Step.beam);
                    calm(me);
                    rotations();
                    steps.after(Step.wail, 60.seconds);
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            unlink(me);
            calm(me);
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }
}
