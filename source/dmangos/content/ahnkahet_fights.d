/// The Nerubian lord, the blood prince, and the mushrooms of the heroic cavern.
module dmangos.content.ahnkahet_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    import dmangos.content.ahnkahet : prisonOpen, unlockPrince;

    private enum uint guardian = 30_176, swarmer = 30_178, guardianEgg = 30_173;
    private enum uint healthy = 30_391, poisonous = 30_435, mini = 57_055, fungus = 56_648;
    private enum uint guardianAura = 56_151, guarded = 56_153; // a guardian's shield over those about it
    private enum uint guardImmunity = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc;
    private immutable Location princeFloor = Location(528.73, -846.00, 13.95, 0.68);
    immutable SpellRule[] spellRules = [SpellRule(55_926, pulsesOnCreature: true),
        SpellRule(57_061, areaSeenFromCenter: true), SpellRule(guardianAura, pulsesOnCreature: true)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(29_309, aggro: [31_884], kill: [31_888, 31_889, 31_890], death: [31_891]), // Elder Nadox
        VoiceRule(29_308, aggro: [31_895], kill: [31_900, 31_901, 31_902], death: [31_903]), // Prince Taldaram
    ];

    @creature("npc_wrath_elder_nadox")
    struct ElderNadox
    {
        enum uint respectElders = 7317; // the criterion: no guardian killed
        enum Step : ubyte { plague, hatch, rage, checkRoom }
        Schedule!Step steps;
        EntityRef[] brood;
        EntityRef protector;
        bool called, enraged;
        Location home;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            home = me.location;
            me.zoneCombat();
            me.signalDungeon(featHolds, respectElders);
            steps.every(Step.plague, 5.seconds, 12.seconds);
            steps.every(Step.hatch, 9.seconds, 10.seconds);
            steps.every(Step.checkRoom, 4.seconds);
            if (me.heroic)
                steps.every(Step.rage, 12.seconds, 13.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (called || !e.after || !e.crossed(50))
                return;
            called = true;
            Location at = home;
            EntityRef[5] eggs;
            const count = me.creaturesNearby(guardianEgg, 35, eggs[]);
            if (count)
                me.locationOf(eggs[me.random(cast(uint)count)], at);
            me.sayText(31_894); // "An Ahn'kahar Guardian hatches!"
            protector = me.summon(guardian, at, 0, me.victim); // its aura shields him (`guardianAura`)
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone && e.summoned.entry == guardian)
                me.signalDungeon(featLost, respectElders);
            if (e.summoned == protector)
                protector = EntityRef.init;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.plague:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(56_130, target);
                break;
            case Step.hatch:
                if (me.random(3) == 0)
                    me.sayOneOf(31_886, 31_887);
                foreach (i; 0 .. 2)
                {
                    Location at = home;
                    at.y += i ? 7 : -7;
                    if (const hatchling = me.summon(swarmer, at, 22_000, me.victim))
                        brood ~= hatchling;
                }
                break;
            case Step.rage:
                foreach (hatchling; brood)
                    if (me.alive(hatchling))
                    {
                        me.castSpell(59_465, hatchling);
                        break;
                    }
                break;
            case Step.checkRoom:
                if (!enraged && me.location.distanceSq2d(home) > 1600)
                {
                    enraged = true;
                    me.castSelf(26_662, triggered: true);
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (hatchling; brood)
                me.despawn(hatchling);
            brood = null;
            if (protector)
                me.despawn(protector);
            protector = EntityRef.init;
            called = enraged = false;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    /// The guardian's aura shields Nadox and the swarmers, not the guardian itself.
    @spell("spell_wrath_ahn_kahar_guardian_aura") @spellIds(guarded)
    struct GuardianAura
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.target.entry == guardian)
                s.exclude();
        }
    }

    @creature("npc_wrath_ahn_kahar_guardian")
    struct AhnKahar
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.self.entry == guardian)
                me.castSelf(guardianAura, triggered: true);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.castSelf(me.self.entry == swarmer ? 56_354 : 56_281, triggered: true);
        }
    }

    @creature("npc_wrath_prince_taldaram")
    struct Taldaram
    {
        enum Step : ubyte { land, thirst, lights, vanish, embrace, release }
        Schedule!Step steps;
        EntityRef hostage;
        EntityRef[] lights;
        uint harm;
        bool descending;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.askDungeon(prisonOpen) != 3)
            {
                me.flying(on: true);
                me.combatMovement(on: false);
                me.castSelf(60_342, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != unlockPrince || descending)
                return;
            descending = true;
            me.sayText(32_350);
            me.removeAura(me.self, 60_342);
            me.castSelf(60_425, triggered: true);
            steps.after(Step.land, 850.msecs);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.thirst, 3.seconds, 9.seconds);
            steps.every(Step.lights, 10.seconds, 30.seconds);
        }

        private void conjure(ref CreatureContext me)
        {
            if (!me.victim)
                return;
            me.castSpell(55_931);
            foreach (i, entry; [30_106u, 31_686u, 31_687u])
            {
                if (i && !me.heroic)
                    break;
                Location at = me.location;
                at.y += 4 * (cast(int)i - 1);
                if (const lamp = me.summon(entry, at, 13_000))
                {
                    lights ~= lamp;
                    Location away;
                    if (me.locationOf(me.victim, away))
                    {
                        away.y += 6 * (cast(int)i - 1);
                        me.moveCreature(lamp, away, 1);
                    }
                }
            }
        }

        private void endEmbrace(ref CreatureContext me)
        {
            if (hostage)
                me.removeAura(hostage, 55_959);
            hostage = EntityRef.init;
            harm = 0;
            me.removeAura(me.self, 55_964);
            me.combatMovement(on: true);
            me.melee(on: true);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.crossed(75) || e.crossed(50) || e.crossed(25))
                steps.after(Step.vanish, 1.seconds);
            if (hostage && (harm += e.amount) >= (me.heroic ? 40_000u : 20_000u))
            {
                steps.cancel(Step.embrace);
                steps.cancel(Step.release);
                endEmbrace(me);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.land:
                me.teleport(princeFloor);
                me.flying(on: false);
                me.combatMovement(on: true);
                me.removeAura(me.self, 60_425);
                break;
            case Step.thirst:
                if (!hostage)
                    me.castSpell(55_968);
                break;
            case Step.lights:
                if (!hostage)
                    conjure(me);
                break;
            case Step.vanish:
                if (hostage) // (still at the last one)
                {
                    steps.after(step, 1.seconds);
                    break;
                }
                hostage = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (!hostage)
                    hostage = me.victim;
                if (hostage)
                {
                    me.sayOneOf(31_896, 31_897);
                    me.castSelf(55_964, triggered: true);
                    me.combatMovement(on: false);
                    me.melee(on: false);
                    steps.after(Step.embrace, 2.seconds);
                }
                break;
            case Step.embrace:
                if (hostage && me.alive(hostage))
                {
                    me.removeAura(me.self, 55_964);
                    me.castSpell(55_966, hostage, triggered: true);
                    me.castSpell(55_959, hostage, triggered: true);
                    me.sayOneOf(31_898, 31_899);
                    steps.after(Step.release, 15.seconds);
                }
                else
                    endEmbrace(me);
                break;
            case Step.release: endEmbrace(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (lamp; lights)
                me.despawn(lamp);
            lights = null;
            endEmbrace(me);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            descending = false;
            if (me.askDungeon(prisonOpen) == 3)
            {
                const release = Signal(EntityRef.init, unlockPrince);
                on(me, release);
            }
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_flame_sphere")
    struct FlameSphere
    {
        enum Step : ubyte { burn, fade }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | guardImmunity);
            me.castSelf(55_891, triggered: true);
            me.castSelf(55_928, triggered: true);
            steps.after(Step.burn, 900.msecs);
            steps.after(Step.fade, 11.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.burn)
            {
                me.removeAura(me.self, 55_891);
                me.castSelf(55_926, triggered: true);
            }
            else
                me.castSelf(55_947, triggered: true);
        }
    }

    /// Where the mushrooms of Amanitar's cavern grow.
    private immutable Location[32] mushroomBeds = [
        Location(373.48f, -856.53f, -74.31f, 0.21f), Location(358.48f, -879.32f, -75.95f, 5.17f),
        Location(356.55f, -846.30f, -72.18f, 3.19f), Location(332.37f, -846.08f, -74.31f, 4.83f),
        Location(360.22f, -862.05f, -75.23f, 1.66f), Location(351.72f, -890.96f, -76.55f, 1.06f),
        Location(345.81f, -869.18f, -77.18f, 1.36f), Location(367.52f, -884.01f, -77.33f, 4.28f),
        Location(370.60f, -868.43f, -74.20f, 0.89f), Location(381.32f, -873.24f, -74.83f, 1.10f),
        Location(371.59f, -873.81f, -74.72f, 1.08f), Location(340.41f, -891.64f, -74.99f, 1.13f),
        Location(368.21f, -851.60f, -74.00f, 4.69f), Location(328.70f, -853.98f, -75.51f, 0.58f),
        Location(366.41f, -876.39f, -75.53f, 5.25f), Location(380.14f, -861.43f, -73.46f, 3.79f),
        Location(373.30f, -888.81f, -79.04f, 5.60f), Location(348.36f, -848.08f, -73.54f, 1.75f),
        Location(352.56f, -882.66f, -75.68f, 3.82f), Location(357.90f, -871.18f, -75.78f, 2.44f),
        Location(360.10f, -842.34f, -71.09f, 4.35f), Location(348.13f, -861.52f, -74.61f, 2.57f),
        Location(401.49f, -866.71f, -73.22f, 0.89f), Location(360.17f, -889.15f, -76.75f, 3.61f),
        Location(350.18f, -907.73f, -74.95f, 5.04f), Location(340.63f, -856.60f, -74.24f, 4.42f),
        Location(366.48f, -859.76f, -74.83f, 1.50f), Location(359.15f, -853.33f, -74.48f, 5.65f),
        Location(375.00f, -879.09f, -75.56f, 1.87f), Location(339.53f, -850.46f, -74.45f, 4.76f),
        Location(337.05f, -864.00f, -75.73f, 4.64f), Location(398.28f, -851.87f, -68.84f, 0.58f),
    ];

    @creature("npc_wrath_amanitar")
    struct Amanitar
    {
        enum Step : ubyte { shrink, bolt, bash, root, grow }
        Schedule!Step steps;
        EntityRef[mushroomBeds.length] mushrooms;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            foreach (i; 0 .. mushroomBeds.length)
                grow(me, i);
            steps.after(Step.grow, between(me, 55_000, 61_000));
            steps.every(Step.shrink, 9.seconds, 28.seconds);
            steps.every(Step.bolt, 5.seconds, 13.seconds);
            steps.every(Step.bash, 11.seconds, 14.seconds);
            steps.every(Step.root, 15.seconds, 17.seconds);
        }

        private void grow(ref CreatureContext me, size_t bed)
        {
            mushrooms[bed] = me.summon(me.random(2) ? healthy : poisonous, mushroomBeds[bed]);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.grow: // where one was used up another comes
                foreach (i, mushroom; mushrooms)
                    if (!me.alive(mushroom))
                        grow(me, i);
                steps.after(step, between(me, 55_000, 61_000));
                break;
            case Step.shrink: me.castSelf(mini); break;
            case Step.bolt: me.castSelf(57_088); break;
            case Step.bash: me.castSpell(57_094); break;
            case Step.root:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(57_095, target);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (spawn; mushrooms)
                me.despawn(spawn);
            mushrooms[] = EntityRef.init;
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(75, players[])])
            {
                me.removeAura(player, mini);
                me.removeAura(player, fungus);
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_ahnkahet_mushroom")
    struct Mushroom
    {
        enum Step : ubyte { feel, wither }
        Schedule!Step steps;
        bool burst;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(me.self.entry == healthy ? 56_740 : 56_741, triggered: true);
            if (me.self.entry == poisonous)
                steps.every(Step.feel, 2400.msecs, 500.msecs); // (once it has grown)
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.wither)
            {
                me.despawn();
                return;
            }
            EntityRef[1] players;
            if (me.playersNear(3, players[]))
                release(me);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after && me.self.entry == poisonous)
                release(me);
        }

        /// Trodden on or struck, a poisonous one gives off its cloud, once, and shrivels.
        private void release(ref CreatureContext me)
        {
            if (burst)
                return;
            burst = true;
            steps.cancel(Step.feel);
            me.castSelf(57_061, triggered: true);
            steps.after(Step.wither, 4850.msecs);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (me.self.entry != healthy)
                return;
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(9, players[])])
                me.removeAura(player, mini);
            me.castSelf(fungus, triggered: true);
        }
    }
}
