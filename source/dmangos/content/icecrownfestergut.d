/// Festergut's gas cycle and Stinky in the Plagueworks.
module dmangos.content.icecrownfestergut;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrown : raidMode, saurfangState;
    import dmangos.content.icecrownplagueworks : festergut, festergutState, festergutStinky;
    import dmangos.content.icecrownweeklies : festergutResidue, leaveResidue;

    private enum Tag sporeBurst = tag!"icecrown.gas_spore_burst";
    private enum uint gasDummy = 36_659, inhale = 69_165, inhaled = 69_166, pungent = 69_195;
    private enum uint gasSpore = 69_279, blightedSpores = 69_290, vileGas = 69_240;
    private enum uint bloat = 72_219, gastricExplosion = 72_227, berserk = 26_662;
    private enum uint gooStalker = 38_556, malleableGoo = 72_296;
    private immutable Location balcony = Location(4324.82f, 3166.03f, 389.3831f, 3.316126f);
    private enum uint decimate = 71_123, mortalWound = 71_127, plagueStench = 71_805;
    private enum uint[3] roomGas = [69_157, 69_162, 69_164];
    private enum uint[3] visualGas = [69_126, 69_152, 69_154];
    private enum uint[4] inoculated = [69_291, 72_101, 72_102, 72_103];
    private enum uint[4] sporeDebuff = [blightedSpores, 71_222, 73_033, 73_034];
    private enum uint[4] pungentVersions = [pungent, 71_219, 73_031, 73_032];
    private enum uint[4] bloatVersions = [bloat, 72_551, 72_552, 72_553];
    private enum uint[4] explosionVersions = [gastricExplosion, 72_228, 72_229, 72_230];
    private enum uint[4] vileVersions = [vileGas, 71_218, 73_019, 73_020];
    private enum uint[4] vileSplash = [69_244, 71_288, 73_173, 73_174];

    immutable SpellRule[] spellRules = [
        SpellRule(roomGas[0], pulsesOnCreature: true),
        SpellRule(roomGas[1], pulsesOnCreature: true),
        SpellRule(roomGas[2], pulsesOnCreature: true),
        SpellRule(plagueStench, pulsesOnCreature: true),
        SpellRule(sporeDebuff[0], harmsFriendsAround: true),
        SpellRule(sporeDebuff[1], harmsFriendsAround: true),
        SpellRule(sporeDebuff[2], harmsFriendsAround: true),
        SpellRule(sporeDebuff[3], harmsFriendsAround: true),
        SpellRule(gastricExplosion, harmsFriendsAround: true),
        SpellRule(explosionVersions[1], harmsFriendsAround: true),
        SpellRule(explosionVersions[2], harmsFriendsAround: true),
        SpellRule(explosionVersions[3], harmsFriendsAround: true),
        SpellRule(vileSplash[0], harmsFriendsAround: true),
        SpellRule(vileSplash[1], harmsFriendsAround: true),
        SpellRule(vileSplash[2], harmsFriendsAround: true),
        SpellRule(vileSplash[3], harmsFriendsAround: true),
    ];

    @creature("boss_wrath_festergut")
    struct Festergut
    {
        enum Step : ubyte { inhale, spores, vile, bloat, goo, berserk }
        Schedule!Step steps;
        EntityRef gas;
        ubyte breaths, mode;
        bool fighting;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(saurfangState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte) me.askDungeon(raidMode);
            fighting = true;
            gas = me.creatureNearby(gasDummy, 80);
            professorsGas(me);
            me.sayText(37_823);
            me.signalDungeon(festergutState, EncounterState.inProgress);
            me.zoneCombat();
            replaceGas(me, 0);
            steps.after(Step.inhale, between(me, 25_000, 30_000));
            steps.after(Step.spores, between(me, 20_000, 25_000));
            steps.after(Step.bloat, between(me, 12_500, 15_000));
            if (mode & 2)
                steps.after(Step.goo, between(me, 13_000, 17_000));
            steps.after(Step.berserk, 300.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == festergutStinky)
                me.sayText(37_830);
            else if (e.id == sporeBurst && fighting)
            {
                const carrier = EntityRef(cast(uint) e.value);
                me.castAs(carrier, sporeDebuff[mode], carrier, triggered: true);
                me.castAs(carrier, inoculated[mode], carrier, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == inhale)
                replaceGas(me, ++breaths);
            else if (e.spell == pungentVersions[mode])
            {
                breaths = 0;
                removeInhaled(me);
                replaceGas(me, 0);
                me.say(-3_900_011);
                professorsGas(me);
            }
        }

        /// The professor lets the gas into the room, with a word about it from his balcony.
        private void professorsGas(ref CreatureContext me)
        {
            if (auto professor = me.creatureNearby(36_678, 180))
                me.sayAs(professor, 37_843);
        }

        private void replaceGas(ref CreatureContext me, uint level)
        {
            foreach (i; 0 .. roomGas.length)
            {
                me.removeAura(me.self, roomGas[i]);
                if (gas)
                    me.removeAura(gas, visualGas[i]);
            }
            if (level >= roomGas.length)
                return;
            me.castSelf(roomGas[level], triggered: true);
            if (gas && !me.hasAura(gas, visualGas[level]))
                me.castAs(gas, visualGas[level], gas, triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.casting)
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.inhale:
                if (me.castSelf(breaths == roomGas.length ? pungent : inhale) != ActionResult.ok)
                {
                    steps.after(step, retry);
                    break;
                }
                if (breaths == roomGas.length)
                {
                    me.sayText(36_707);
                    me.sayText(37_829);
                    steps.after(Step.spores, between(me, 20_000, 25_000));
                }
                steps.after(step, between(me, 33_500, 35_000));
                break;
            case Step.spores:
                me.sayText(36_706);
                me.say(-3_900_010);
                withTargets(me, mode & 1 ? 3 : 2, favorRanged: false, use: (player) {
                    me.castAs(player, gasSpore, player, triggered: true);
                });
                steps.after(step, between(me, 40_000, 45_000));
                steps.after(Step.vile, between(me, 28_000, 35_000));
                break;
            case Step.vile:
                withTargets(me, (mode & 1) ? 3 : 1, favorRanged: true, use: (player) {
                    me.castSpell(vileGas, player, triggered: true);
                });
                steps.after(step, between(me, 28_000, 35_000));
                break;
            case Step.bloat:
                steps.after(step, me.castSpell(bloat, me.victim) == ActionResult.ok
                    ? between(me, 15_000, 17_500) : retry);
                break;
            case Step.goo:
                auto target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (target)
                    if (const thrower = me.summon(gooStalker, balcony, 6000))
                        me.castAs(thrower, malleableGoo, target, triggered: true);
                steps.after(step, mode & 1 ? between(me, 10_000, 15_000) : between(me, 30_000, 35_000));
                break;
            case Step.berserk:
                me.sayText(37_827);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void withTargets(ref CreatureContext me, uint wanted, bool favorRanged,
            scope void delegate(EntityRef) use)
        {
            EntityRef[25] nearby, eligible;
            const count = me.playersNear(75, nearby[]);
            size_t pool;
            foreach (player; nearby[0 .. count])
                if (!favorRanged || !me.inMeleeReach(player))
                    eligible[pool++] = player;
            if (favorRanged && pool < ((mode & 1) ? 8 : 3))
            {
                foreach (player; nearby[0 .. count])
                    if (me.inMeleeReach(player) && player != me.victim)
                        eligible[pool++] = player;
            }
            while (wanted-- && pool)
            {
                const index = me.random(cast(uint) pool);
                const player = eligible[index];
                eligible[index] = eligible[--pool];
                use(player);
            }
        }

        private void cleanUp(ref CreatureContext me)
        {
            fighting = false;
            steps.clear();
            breaths = 0;
            replaceGas(me, cast(uint) roomGas.length);
            removeInhaled(me);
            me.removeAura(me.self, berserk);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(100, nearby[])])
            {
                me.removeAura(player, gasSpore);
                me.removeAura(player, sporeDebuff[mode]);
                me.removeAura(player, inoculated[mode]);
                me.removeAura(player, bloatVersions[mode]);
            }
        }

        private void removeInhaled(ref CreatureContext me)
        {
            me.removeAura(me.self, inhaled);
            me.removeAura(me.self, 71_912);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            cleanUp(me);
            me.signalDungeon(festergutState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            leaveResidue(me, festergutResidue);
            me.sayText(37_826);
            me.signalDungeon(festergutState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 37_824 : 37_825);
        }
    }

    @creature("npc_wrath_festergut_goo_stalker")
    struct GooStalker
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }
    }

    @spell("spell_icecrown_festergut_malleable_goo")
    @spellIds(72_297, 72_548, 72_549, 72_550)
    struct GooSplash
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer)
                s.exclude();
        }
    }

    @spell("spell_icecrown_vile_gas")
    @spellIds(vileVersions[0], vileVersions[1], vileVersions[2], vileVersions[3])
    struct VileGas
    {
        void on(ref SpellContext s, const ref AuraTickEnded e)
        {
            if (e.effect != 2 || !e.target.isPlayer || !s.health(e.target))
                return;
            foreach (i, spell; vileVersions)
                if (spell == s.spellId)
                {
                    s.castSpell(e.target, vileSplash[i], e.target);
                    return;
                }
        }
    }

    @spell("spell_icecrown_gas_spore")
    @spellIds(gasSpore)
    struct GasSpore
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (!e.expired || !e.target.isPlayer || !s.health(e.target))
                return;
            EntityRef[1] bosses;
            if (s.creaturesNearby(e.target, festergut, 100, bosses[]))
                s.signal(bosses[0], sporeBurst, cast(int) e.target.guid);
        }
    }

    @creature("npc_wrath_stinky")
    struct Stinky
    {
        enum Step : ubyte { decimate, wound }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.castSelf(plagueStench, triggered: true);
            steps.every(Step.decimate, between(me, 25_000, 30_000), 30.seconds);
            steps.every(Step.wound, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.decimate)
                me.castSelf(decimate);
            else if (me.victim)
                me.castSpell(mortalWound, me.victim);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
        void on(ref CreatureContext me, const ref Died e) { me.signalDungeon(festergutStinky); }
    }

    @spell("spell_icecrown_spore_inoculation")
    @spellIds(sporeDebuff[0], sporeDebuff[1], sporeDebuff[2], sporeDebuff[3])
    struct SporeInoculation
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (!e.expired || !e.target.isPlayer || !s.health(e.target))
                return;
            foreach (i, spell; sporeDebuff)
                if (spell == s.spellId)
                    s.castSpell(e.target, inoculated[i], e.target);
        }
    }

    @spell("spell_icecrown_pungent_blight")
    @spellIds(pungentVersions[0], pungentVersions[1], pungentVersions[2], pungentVersions[3])
    struct PungentBlight
    {
        void on(ref SpellContext s, const ref SpellFinished e)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. s.playersNear(e.caster, 100, nearby[])])
                foreach (spell; inoculated)
                    s.removeAura(player, spell);
        }
    }

    @spell("spell_icecrown_gastric_bloat")
    @spellIds(bloatVersions[0], bloatVersions[1], bloatVersions[2], bloatVersions[3])
    struct GastricBloat
    {
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            if (e.stacks != 10)
                return;
            s.removeAura(e.target, s.spellId);
            foreach (i, spell; bloatVersions)
                if (spell == s.spellId)
                {
                    s.castSpell(e.target, explosionVersions[i], e.target);
                    return;
                }
        }
    }

    @spell("spell_icecrown_stinky_decimate")
    @spellIds(decimate)
    struct Decimate
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            import std.algorithm.comparison : max;

            const left = max(1, s.maxHealth(e.target) / 20);
            if (e.target.isPlayer && s.health(e.target) > left)
                s.setHealth(e.target, left);
        }
    }
}
