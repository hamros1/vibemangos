/// The joust, the two Argent trials and the Black Knight's three forms.
module dmangos.content.trialofchampion_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.trialofchampion : eadric, paletress, enterRing, yieldMatch, roundStatus;

    private enum uint shield = 66_515, hammer = 66_867, hammerStun = 66_940;
    private enum uint guarded = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;
    private enum uint[3] memories = [34_942, 35_045, 35_052];

    immutable SpellRule[] spellRules = [SpellRule(66_935, areaSeenFromCenter: true),
        SpellRule(66_867, explicitTargetEffects: 1)];

    @creature("npc_wrath_trial_champion_jousting_mount")
    struct ChampionMount
    {
        enum Step : ubyte { thrust, charge, breakShield, defend }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!me.askDungeon(roundStatus))
                return;
            me.castSelf(66_482, triggered: true);
            steps.every(Step.thrust, 2.seconds, 3.seconds);
            steps.every(Step.charge, 7.seconds, 13.seconds);
            steps.every(Step.breakShield, 5.seconds, 8.seconds);
            steps.every(Step.defend, 12.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.thrust: me.castSpell(62_544); break;
            case Step.charge: me.castSpell(63_010); break;
            case Step.breakShield: me.castSpell(68_504); break;
            case Step.defend: me.castSelf(66_482); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_marshal_jacob_alerius", "npc_wrath_ambrose_boltspark", "npc_wrath_colosos",
        "npc_wrath_jaelyne_evensong", "npc_wrath_lana_stouthammer")
    struct GrandChampion
    {
        enum Step : ubyte { frequent, special, defense, finisher }
        Schedule!Step steps;
        ubyte role;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.vehicleOf(me.self))
                return;
            startFight(me);
        }

        private void startFight(ref CreatureContext me)
        {
            switch (me.self.entry)
            {
            case 34_705, 35_572: role = 0; break;
            case 34_702, 35_569: role = 1; break;
            case 34_701, 35_571: role = 2; break;
            case 34_657, 35_570: role = 3; break;
            default: role = 4; break;
            }
            if (role == 1 || role == 2 || role == 3)
                me.rangedMode(on: true, distance: 18);
            me.zoneCombat();
            steps.every(Step.frequent, 3.seconds, 5.seconds);
            steps.every(Step.special, 7.seconds, 12.seconds);
            steps.every(Step.defense, 9.seconds, 15.seconds);
            steps.every(Step.finisher, 15.seconds, 22.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == enterRing && me.inCombat && !me.vehicleOf(me.self))
                startFight(me);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.frequent:
                enum uint[5] direct = [68_783, 66_042, 67_529, 65_868, 67_709];
                me.castSpell(direct[role]);
                break;
            case Step.special:
                enum uint[5] area = [63_784, 66_044, 0, 0, 67_706];
                if (area[role])
                    me.castSelf(area[role]);
                else
                    me.castSpell(role == 2 ? 67_528 : 66_081, role == 2 ? me.self : me.victim);
                break;
            case Step.defense:
                if (role == 1 || role == 2)
                    me.castSelf(role == 1 ? 66_045 : 67_530);
                else if (role == 3)
                    me.castSpell(66_083);
                break;
            case Step.finisher:
                enum uint[5] aimed = [67_540, 66_043, 67_534, 66_081, 67_701];
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(aimed[role], target);
                break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_trial_argent_entrance_soldiers")
    struct ArgentSoldier
    {
        enum Step : ubyte { ability }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.ability, 4.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            switch (me.self.entry)
            {
            case 35_309: me.castSelf(66_865); break;
            case 35_307: me.castSpell(66_536); break;
            default: me.castSpell(67_235); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_eadric_the_pure", "npc_wrath_argent_confessor_paletress")
    struct ArgentChampion
    {
        enum Step : ubyte { primary, secondary, third, throwHammer, concede }
        Schedule!Step steps;
        EntityRef marked, memory;
        bool called, surrendered;

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.primary, 4.seconds, 8.seconds);
            steps.every(Step.secondary, 8.seconds, 13.seconds);
            steps.every(Step.third, 13.seconds, 22.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (surrendered)
                return;
            if (!e.after)
            {
                surrendered = true;
                me.holdCombat(on: true);
                steps.clear();
                me.interrupt();
                me.melee(on: false);
                me.combatMovement(on: false);
                me.unitFlags(guarded);
                me.standState(StandState.kneel);
                // "I yield! I submit. Excellent work. May I run away now?" or "Excellent work!"
                me.sayText(me.self.entry == eadric ? 35_761 : 35_232);
                steps.after(Step.concede, 1.seconds);
            }
            else if (me.self.entry == paletress && !called && e.crossed(25))
            {
                called = true;
                me.sayText(35_764); // "Take this time to consider your past deeds."
                me.interrupt();
                me.castSelf(66_546, triggered: true);
                me.castSelf(shield, triggered: true);
                me.castSelf(66_680, triggered: true);
                Location at = me.location;
                at.x += 8;
                memory = me.summon(memories[me.random(cast(uint)memories.length)], at, 0, me.victim);
                if (!memory)
                    me.removeAura(me.self, shield);
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (memory && memory == e.summoned)
            {
                memory = EntityRef.init;
                me.removeAura(me.self, shield);
                me.sayText(35_231); // "Even the darkest memory fades when confronted!"
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.concede)
            {
                me.holdCombat(on: false);
                me.setFaction(Faction.friendly);
                me.signalDungeon(yieldMatch);
                return;
            }
            if (me.self.entry == eadric)
            {
                final switch (step)
                {
                case Step.primary: me.castSelf(66_865); break;
                case Step.secondary:
                    me.sayText(35_415); // "%s begins to radiate light. Shield your eyes!"
                    me.castSelf(66_935);
                    break;
                case Step.third:
                    marked = me.selectTarget(Pick.random, PickFilter.player);
                    if (marked)
                    {
                        me.sayText(35_408, marked); // "%s targets $n with the Hammer of the Righteous!"
                        me.sayText(35_442);         // "Hammer of the Righteous!"
                        me.castSpell(66_863, marked, triggered: true);
                        steps.after(Step.throwHammer, 1300.msecs);
                    }
                    break;
                case Step.throwHammer:
                    if (marked)
                        me.castSpell(hammer, marked, triggered: true);
                    marked = EntityRef.init;
                    break;
                case Step.concede: break;
                }
            }
            else
                switch (step)
                {
                case Step.primary: me.castSpell(66_536); break;
                case Step.secondary: me.castSpell(66_538); break;
                case Step.third: me.castSelf(66_537); break;
                default: break;
                }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (surrendered)
                return;
            steps.clear();
            called = false;
            if (memory)
                me.despawn(memory);
            memory = marked = EntityRef.init;
            me.unitFlags(guarded, set: false);
            me.removeAura(me.self, shield);
        }
    }

    @spell("spell_wrath_trial_throw_hammer") @spellIds(hammer)
    struct CatchHammer
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.target.isPlayer)
                return;
            spell.consume();
            if (spell.hasAura(e.target, hammerStun))
                spell.castSpell(e.caster, 66_903, e.target);
            else
                spell.castSpell(e.caster, 66_904, e.target);
        }
    }

    @creature("npc_wrath_confessors_memory")
    struct ConfessorMemory
    {
        enum Step : ubyte { wounds, shadows, fear }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.wounds, 3.seconds, 9.seconds);
            steps.every(Step.shadows, 7.seconds, 12.seconds);
            steps.every(Step.fear, 11.seconds, 17.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.wounds: me.castSpell(66_620); break;
            case Step.shadows:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(66_619, target);
                break;
            case Step.fear:
                me.sayText(35_491); // "%s begins to invoke the Waking Nightmare!"
                me.castSelf(66_552);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_the_black_knight")
    struct BlackKnight
    {
        enum Step : ubyte { ice, plague, strike, respite, deathBite, mark, reform, explode }
        Schedule!Step steps;
        EntityRef[] risen;
        ubyte form;
        bool changing;

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            rotate();
        }

        private void rotate()
        {
            if (form < 2)
            {
                steps.every(Step.ice, 4.seconds, 9.seconds);
                steps.every(Step.plague, 7.seconds, 12.seconds);
                steps.every(Step.strike, 11.seconds, 13.seconds);
                steps.every(Step.respite, 13.seconds, 16.seconds);
                if (form == 1)
                    steps.every(Step.explode, 10.seconds, 14.seconds);
            }
            else
            {
                steps.every(Step.deathBite, 2.seconds, 5.seconds);
                steps.every(Step.mark, 7.seconds, 10.seconds);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after || changing || form == 2)
                return;
            changing = true;
            ++form;
            steps.clear();
            me.interrupt();
            me.unitFlags(guarded);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.holdCombat(on: true);
            me.standState(StandState.dead);
            steps.after(Step.reform, 3200.msecs);
        }

        private void reform(ref CreatureContext me)
        {
            changing = false;
            me.setOwnHealth(me.maxHealth());
            me.castSelf(67_693, triggered: true);
            // "My rotting flesh was just getting in the way!" and "I have no need for bones to best you!"
            me.sayText(form == 1 ? 35_771 : 35_772);
            me.display(form == 1 ? 29_806 : 29_807);
            me.unitFlags(guarded, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            me.standState(StandState.stand);
            me.zoneCombat();
            me.holdCombat(on: false);
            me.deathPrevention(on: form < 2);
            if (form == 1)
            {
                me.castSelf(67_761, triggered: true);
                foreach (i; 0 .. 3)
                {
                    Location at = me.location;
                    at.x += (cast(int)i - 1) * 7;
                    at.y += 7;
                    if (const ghoul = me.summon(35_545, at, 38_000, me.victim))
                        risen ~= ghoul;
                }
            }
            rotate();
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.ice: me.castSpell(67_718); break;
            case Step.plague: me.castSpell(67_724); break;
            case Step.strike: me.castSpell(67_725); break;
            case Step.respite:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(67_745, target);
                break;
            case Step.deathBite: me.castSelf(67_808); break;
            case Step.mark:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(67_823, target);
                break;
            case Step.reform: reform(me); break;
            case Step.explode:
                foreach (ref ghoul; risen)
                    if (ghoul && me.alive(ghoul))
                    {
                        me.castAs(ghoul, 67_751, ghoul, triggered: true);
                        me.despawn(ghoul, 500);
                        ghoul = EntityRef.init;
                        break;
                    }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (ghoul; risen)
                if (ghoul)
                    me.despawn(ghoul);
            risen = null;
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            changing = false;
            form = 0;
            me.deathPrevention(on: true);
            me.unitFlags(guarded, set: false);
            me.display(0);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.castSelf(68_663, triggered: true);
            clear(me);
        }
    }
}
