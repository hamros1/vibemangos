/// Krik'thir's watchers, Hadronox's climb, and the buried king of Azjol-Nerub.
module dmangos.content.azjolnerub_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.azjolnerub : krikthir, hadronox, beginDescent, gatesWebbed, watchHimDie;
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;

    private enum uint narjil = 28_729, gashra = 28_730, silthik = 28_731;
    private enum uint warrior = 28_732, caster = 28_733, skirmisher = 28_734;
    private enum uint swarmer = 28_735, infector = 28_736;
    private enum uint wrap = 52_086, enclosed = 52_087;
    private enum uint impale = 29_184, assassin = 29_214, darter = 29_213, guardian = 29_216, venomancer = 29_217;
    private enum uint carrion = 29_209, poison = 53_030;
    private enum Tag wakeWatchers = tag!"azjol.wake_watchers";
    private struct Placement { uint entry; Location at; }
    private immutable Placement[9] watchers = [
        Placement(narjil, Location(511.81, 666.49, 776.28, 0.98)),
        Placement(warrior, Location(506.52, 664.38, 776.98, 0.93)),
        Placement(caster, Location(506.18, 669.93, 776.31, 0.86)),
        Placement(gashra, Location(526.66, 663.61, 775.81, 1.24)),
        Placement(warrior, Location(531.03, 658.17, 776.24, 1.34)),
        Placement(skirmisher, Location(521.82, 659.47, 776.31, 1.19)),
        Placement(silthik, Location(543.83, 665.12, 776.25, 1.55)),
        Placement(skirmisher, Location(550.05, 668.13, 776.28, 1.66)),
        Placement(caster, Location(549.69, 662.01, 776.99, 1.64)),
    ];
    private immutable Location[3] passage = [Location(532.1, 551.1, 693.7, 0.44),
        Location(549.4, 578.3, 728.2, 1.15), Location(527.5, 545.8, 731.9, 0.93)];
    private immutable Location chamber = Location(551.02, 248.28, 223.97, 1.57);

    immutable SpellRule[] spellRules = [SpellRule(enclosed, summonsWildCreature: true),
        SpellRule(poison, notifiesOnCreatureDeath: true), SpellRule(53_454, areaSeenFromCenter: true),
        SpellRule(53_467, pulsesOnCreature: true), SpellRule(53_334, pulsesOnCreature: true),
        SpellRule(59_433, effectChances: [100, 100, 0])];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(krikthir, kill: [32_273, 32_274], death: [32_283]),
        VoiceRule(29_120, aggro: [32_308], kill: [32_311, 32_310, 32_309], death: [32_317]), // Anub'arak
    ];

    @creature("npc_wrath_krik_thir_the_gatewatcher")
    struct Krikthir
    {
        enum Step : ubyte { patrol, flay, fatigue, swarm, nextGroup, join }
        Schedule!Step steps;
        EntityRef[9] sentries;
        EntityRef[] crawling;
        ubyte sent, beaten; // the packs that have gone for the party, and those of them all dead: a bit each
        bool frenzy, greeted, challenged;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.defensive); // (he sends his watchers, and leaves those he sees to them)
            foreach (i, foe; watchers)
                sentries[i] = me.summon(foe.entry, foe.at, 0);
            me.signalDungeon(featHolds, watchHimDie);
            steps.every(Step.patrol, 2.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone && (e.summoned.entry == narjil || e.summoned.entry == gashra || e.summoned.entry == silthik))
                me.signalDungeon(featLost, watchHimDie);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            challenge(me);
            me.zoneCombat();
            steps.every(Step.flay, 3.seconds, 7.seconds);
            steps.every(Step.fatigue, 9.seconds, 11.seconds);
            steps.every(Step.swarm, 13.seconds, 20.seconds);
            steps.cancel(Step.patrol);
            steps.cancel(Step.join);
            steps.every(Step.nextGroup, 4.seconds, 22.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!frenzy && e.after && e.after <= 12)
            {
                frenzy = true;
                me.castSelf(28_747, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != wakeWatchers)
                return;
            foreach (i, actor; sentries)
                if (e.from == actor)
                {
                    const head = i / 3 * 3;
                    const target = EntityRef(cast(uint)e.value);
                    sent |= cast(ubyte)(1u << i / 3);
                    if (!challenged && !me.inCombat)
                    {
                        steps.every(Step.nextGroup, 60.seconds);
                        steps.after(Step.join, me.heroic ? 200.seconds : 180.seconds);
                    }
                    challenge(me);
                    foreach (guard; sentries[head .. head + 3])
                        if (me.alive(guard) && guard != e.from)
                            me.attack(guard, target);
                    return;
                }
        }

        /// "This kingdom belongs to the Scourge!", as the first of them, or he himself, meets the party.
        private void challenge(ref CreatureContext me)
        {
            if (!challenged)
                me.sayText(32_271);
            challenged = true;
        }

        private void nextGroup(ref CreatureContext me)
        {
            const foe = prey(me);
            foreach (pack; 0 .. 3)
            {
                if (sent & (1u << pack) || !standing(me, pack) || !foe)
                    continue;
                sent |= cast(ubyte)(1u << pack);
                me.sayOneOf(32_275, 32_276, 32_277);
                foreach (guard; sentries[pack * 3 .. pack * 3 + 3])
                    if (me.alive(guard))
                        me.attack(guard, foe);
                return;
            }
        }

        private bool standing(ref CreatureContext me, uint pack)
        {
            foreach (guard; sentries[pack * 3 .. pack * 3 + 3])
                if (me.alive(guard))
                    return true;
            return false;
        }

        /// Whom he sends them at: his own victim, or one of the party before his gate.
        private EntityRef prey(ref CreatureContext me)
        {
            EntityRef[1] near;
            if (me.victim)
                return me.victim;
            return me.playersNear(120, near[]) ? near[0] : EntityRef.init;
        }

        /// A pack he sent that is dead brings the next at once; the party gone, all is as it was.
        private void watchPacks(ref CreatureContext me)
        {
            if (!challenged)
                return;
            if (!prey(me))
            {
                muster(me);
                return;
            }
            foreach (pack; 0 .. 3)
                if (sent & (1u << pack) && !(beaten & (1u << pack)) && !standing(me, pack))
                {
                    beaten |= cast(ubyte)(1u << pack);
                    nextGroup(me);
                    steps.every(Step.nextGroup, 60.seconds);
                }
        }

        private void muster(ref CreatureContext me)
        {
            steps.clear();
            steps.every(Step.patrol, 2.seconds);
            foreach (i, ref actor; sentries)
            {
                if (actor)
                    me.despawn(actor);
                actor = me.summon(watchers[i].entry, watchers[i].at);
            }
            me.signalDungeon(featHolds, watchHimDie);
            frenzy = challenged = false;
            sent = beaten = 0;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.patrol:
                foreach (i, foe; watchers)
                    if (!sentries[i])
                        sentries[i] = me.summon(foe.entry, foe.at);
                watchPacks(me);
                EntityRef[1] near;
                if (!greeted && !challenged && me.playersNear(60, near[]))
                {
                    greeted = true;
                    me.sayOneOf(32_278, 32_279, 32_280); // to his watchers: "I sense the living. Be ready."
                }
                break;
            case Step.flay: me.castSpell(52_586); break;
            case Step.fatigue:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(52_592, target);
                break;
            case Step.swarm:
                me.sayOneOf(32_281, 32_282);
                foreach (i; 0 .. 5)
                {
                    Location at = me.location;
                    at.x += (cast(int)i - 2) * 3;
                    at.y += 8;
                    if (const actor = me.summon(i == 0 ? infector : swarmer, at, 25_000, me.victim))
                        crawling ~= actor;
                }
                break;
            case Step.nextGroup: nextGroup(me); break;
            case Step.join:
                if (const foe = prey(me))
                    me.attack(foe);
                break;
            }
        }

        private void clearSwarm(ref CreatureContext me)
        {
            foreach (actor; crawling)
                me.despawn(actor);
            crawling = null;
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearSwarm(me);
            muster(me);
        }
        void on(ref CreatureContext me, const ref Died e) { clearSwarm(me); }
    }

    @creature("npc_wrath_watcher_narjil", "npc_wrath_watcher_gashra", "npc_wrath_watcher_silthik")
    struct Watcher
    {
        enum Step : ubyte { bite, web, special }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (e.enemy.isPlayer && me.owner.entry == krikthir)
                me.signal(me.owner, wakeWatchers, cast(int)e.enemy.guid);
            steps.every(Step.bite, 5.seconds, 10.seconds);
            steps.every(Step.web, 9.seconds, 17.seconds);
            steps.every(Step.special, 12.seconds, 16.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bite: me.castSpell(52_469); break;
            case Step.web:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(wrap, target);
                break;
            case Step.special:
                if (me.self.entry == gashra)
                    me.castSelf(52_470);
                else
                    me.castSelf(me.self.entry == narjil ? 52_524 : 52_493);
                break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @spell("spell_wrath_azjol_web_wrap") @spellIds(wrap)
    struct WebWrap
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.expired && e.effect == 0 && e.target.isPlayer && spell.health(e.target))
                spell.castSpell(e.target, enclosed, e.target);
        }
    }

    @creature("npc_wrath_web_wrap")
    struct Cocoon
    {
        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }
        void on(ref CreatureContext me, const ref Died e) { me.removeAura(me.owner, enclosed); }
        void on(ref CreatureContext me, const ref Unsummoned e) { me.removeAura(me.owner, enclosed); }
    }

    @creature("npc_wrath_anub_ar_warrior", "npc_wrath_anub_ar_shadowcaster", "npc_wrath_anub_ar_skirmisher")
    struct BridgeSoldier
    {
        enum Step : ubyte { attack, fixate }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.attack, 4.seconds, 9.seconds);
            if (me.self.entry == skirmisher)
                steps.every(Step.fixate, 6.seconds, 20.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.fixate) // a charge at another of its enemies, whom it then keeps to for ten seconds
            {
                const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (player && me.castSpell(52_538, player, triggered: true) == ActionResult.ok)
                    me.castSpell(52_536, player, triggered: true);
                return;
            }
            switch (me.self.entry)
            {
            case warrior: me.castSpell(52_532); break;
            case caster: me.castSpell(52_534); break;
            case skirmisher: me.castSpell(52_540); break;
            default: break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    /// The three packs sent to stop the invaders: a Crusher and two more each. Where each comes from, and where it stands.
    private struct PackMember { uint entry; Location from, post; }
    private enum uint crusher = 28_922, champion = 29_117, fiend = 29_118, necromancer = 29_119, packSize = 3;
    private immutable PackMember[9] packs = [
        PackMember(crusher, Location(529.69, 547.13, 731.92, 4.80)),
        PackMember(champion, Location(539.21, 549.75, 732.87, 4.56)),
        PackMember(fiend, Location(520.39, 548.79, 732.01, 5.01)),
        PackMember(crusher, Location(493.48, 603.34, 760.56, 5.44), Location(517.51, 561.44, 734.03, 4.52)),
        PackMember(champion, Location(490.44, 604.34, 763.18, 5.63), Location(527.31, 559.52, 732.94, 4.74)),
        PackMember(necromancer, Location(488.83, 609.28, 767.59, 5.59), Location(507.69, 563.35, 734.90, 4.52)),
        PackMember(crusher, Location(566.98, 602.57, 759.64, 3.89), Location(543.41, 551.73, 732.05, 4.00)),
        PackMember(fiend, Location(569.35, 605.00, 763.21, 4.18), Location(550.96, 545.17, 731.90, 4.00)),
        PackMember(necromancer, Location(572.47, 607.41, 767.18, 3.94), Location(535.10, 552.90, 732.84, 4.00)),
    ];
    private enum Tag packMet = tag!"azjol.crusher_pack_met";

    /// She climbs a third of the way for each Crusher that falls, and at the top webs the doors her attackers come by.
    @creature("npc_wrath_hadronox")
    struct Hadronox
    {
        enum Step : ubyte { watch, march, attackers, poison, cloud, grab, armor }
        Schedule!Step steps;
        EntityRef[packs.length] guards;
        EntityRef[] attackers;
        bool active, breached, sealed, climbing;
        ubyte path, fallen; // how far she is up the tunnel, and how many Crushers have died

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == beginDescent && !active)
            {
                active = true;
                post(me, 0);
            }
            else if (e.id == packMet)
                foreach (i, guard; guards)
                    if (guard == e.from)
                        meet(me, i / packSize, guard, EntityRef(cast(uint)e.value));
        }

        private void post(ref CreatureContext me, size_t pack)
        {
            foreach (i; pack * packSize .. (pack + 1) * packSize)
            {
                guards[i] = me.summon(packs[i].entry, packs[i].from);
                if (pack && guards[i])
                    me.moveCreature(guards[i], packs[i].post, 1, run: true);
            }
        }

        /// The party and a pack have met: all of it fights, and the first time the alarm is raised.
        private void meet(ref CreatureContext me, size_t pack, EntityRef first, EntityRef foe)
        {
            foreach (guard; guards[pack * packSize .. (pack + 1) * packSize])
                if (guard != first && me.alive(guard))
                    me.attack(guard, foe);
            if (breached)
                return;
            breached = true;
            me.sayAs(guards[0], 29_473); // "The gate has been breached! Quickly, divert forces ..."
            post(me, 1);
            post(me, 2);
            me.holdCombat(on: true);
            steps.every(Step.attackers, 15.seconds, 15.seconds);
            steps.every(Step.watch, 3.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (e.enemy.isPlayer)
                me.zoneCombat();
            steps.every(Step.armor, 4.seconds, 12.seconds);
            steps.every(Step.poison, 8.seconds, 14.seconds);
            steps.every(Step.cloud, 11.seconds, 16.seconds);
            steps.every(Step.grab, 17.seconds, 22.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (e.gone || e.summoned.entry != crusher || fallen == passage.length)
                return;
            ++fallen;
            if (!climbing)
                steps.after(Step.march, 1.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != 1)
                return;
            climbing = false;
            steps.cancel(Step.march);
            me.combatMovement(on: true);
            if (path < fallen)
                steps.after(Step.march, 1.seconds);
            else if (path == passage.length)
            {
                sealed = true;
                me.castSelf(53_177, triggered: true);
                me.castSelf(53_185, triggered: true);
                me.signalDungeon(gatesWebbed, 1);
                steps.cancel(Step.attackers);
                me.zoneCombat();
            }
        }

        private void sendAttackers(ref CreatureContext me)
        {
            enum uint[3] mobs = [29_062, 29_063, 29_064];
            const at = passage[$ - 1];
            foreach (i, entry; mobs)
            {
                Location spot = at;
                spot.x += (cast(int)i - 1) * 3;
                if (const actor = me.summon(entry, spot, 25_000, me.self))
                    attackers ~= actor;
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(150, players[]))
                {
                    const fighting = me.inCombat;
                    me.holdCombat(on: false);
                    me.evade();
                    if (!fighting) // (no fight of hers ends: she only goes back)
                        begin(me);
                }
                break;
            case Step.march:
                if (me.victim.isPlayer) // (she is kept from the doors)
                {
                    steps.after(Step.march, 3.seconds);
                    break;
                }
                if (!climbing)
                {
                    climbing = true;
                    ++path;
                    me.sayText(29_852); // "%s moves up the tunnel!"
                }
                me.combatMovement(on: false);
                me.moveNow(passage[path - 1], 1);
                steps.after(Step.march, 8.seconds); // (again, if webs or a blow stopped her)
                break;
            case Step.attackers: sendAttackers(me); break;
            case Step.armor: me.castSpell(53_418); break;
            case Step.poison: me.castSelf(poison); break;
            case Step.cloud:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(53_400, target);
                break;
            case Step.grab: me.castSelf(57_731); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; attackers)
                me.despawn(actor);
            attackers = null;
        }

        /// As it was before the party came: the first pack alone at the top of the tunnel, and she at its foot.
        private void begin(ref CreatureContext me)
        {
            clear(me);
            foreach (ref guard; guards)
            {
                if (guard)
                    me.despawn(guard);
                guard = EntityRef.init;
            }
            breached = sealed = climbing = false;
            path = fallen = 0;
            me.combatMovement(on: true);
            me.signalDungeon(gatesWebbed, 0);
            if (active)
                post(me, 0);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            me.holdCombat(on: false);
            begin(me);
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    /// One of a Crusher's pack met the party: she who calls the packs is told.
    private void tellOfInvaders(ref CreatureContext me, EntityRef enemy)
    {
        if (enemy.isPlayer && me.owner.entry == hadronox)
            me.signal(me.owner, packMet, cast(int)enemy.guid);
    }

    @creature("npc_wrath_anub_ar_crusher")
    struct Crusher
    {
        static immutable Ability[] abilities = [
            { label: "smash", spell: 53_318, heroicSpell: 59_346, first: span(6000, 10_000), every: span(12_000, 18_000),
              heroicEvery: span(9000, 12_000) },
            { label: "frenzy", spell: 53_801, aim: Aim.self, when: healthBelow(30), say: 10_645 },
        ];
        Abilities!abilities casts;
        void on(ref CreatureContext me, const ref EnteredCombat e) { tellOfInvaders(me, e.enemy); }
    }

    @creature("npc_wrath_anub_ar_champion_29117", "npc_wrath_anub_ar_champion_29062")
    struct Champion
    {
        static immutable Ability[] abilities = [
            { label: "rend", spell: 53_317, heroicSpell: 59_343, first: span(4000, 8000), every: span(15_000, 18_000) },
            { label: "pummel", spell: 53_394, heroicSpell: 59_344, when: When(Who.target, UnitTest(33, 5, 0)),
              first: span(9000, 12_000), every: span(12_000, 17_000) },
        ];
        Abilities!abilities casts;
        void on(ref CreatureContext me, const ref EnteredCombat e) { tellOfInvaders(me, e.enemy); }
    }

    @creature("npc_wrath_anub_ar_crypt_fiend_29118", "npc_wrath_anub_ar_crypt_fiend_29063")
    struct CryptFiend
    {
        static immutable Ability[] abilities = [
            { label: "wound", spell: 53_330, heroicSpell: 59_348, first: span(4000, 7000), every: span(9000, 12_000) },
            { label: "webs", spell: 53_322, heroicSpell: 59_347, aim: Aim.random, first: span(9000, 12_000),
              every: span(13_000, 17_000), heroicEvery: span(10_000, 13_000) },
        ];
        Abilities!abilities casts;
        void on(ref CreatureContext me, const ref EnteredCombat e) { tellOfInvaders(me, e.enemy); }
    }

    @creature("npc_wrath_anub_ar_necromancer_29119", "npc_wrath_anub_ar_necromancer_29064")
    struct Necromancer
    {
        static immutable Ability[] abilities = [
            { label: "bones", spell: 53_334, aim: Aim.self, first: span(14_000, 17_000), every: span(23_000, 27_000) },
            { label: "bolt", spell: 53_333, heroicSpell: 59_357, first: span(1000), every: span(4000, 6000) },
        ];
        Abilities!abilities casts;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.rangedMode(on: true, distance: 15);
            tellOfInvaders(me, e.enemy);
        }
    }

    @spell("spell_wrath_hadronox_leech_poison") @spellIds(poison)
    struct LeechPoison
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.caster.entry == hadronox && !spell.health(e.target))
                spell.castSpell(e.caster, 53_800, e.caster);
        }
    }

    @creature("npc_wrath_anub_arak")
    struct Anubarak
    {
        enum Step : ubyte { pound, swarm, beetles, impale, reinforcements, watch, emerge }
        Schedule!Step steps;
        EntityRef[] attackers, burrows;
        ubyte threshold, surviving;
        bool underground;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            threshold = 75;
            me.zoneCombat();
            me.signalDungeon(timeFeat, 20_381); // Gotta Go!
            rotations();
        }

        private void rotations()
        {
            steps.every(Step.pound, 8.seconds, 15.seconds);
            steps.every(Step.swarm, 16.seconds, 25.seconds);
            steps.every(Step.beetles, 12.seconds, 19.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (underground || !threshold || !e.after || e.after > threshold)
                return;
            underground = true;
            threshold -= 25;
            steps.clear();
            me.interrupt();
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible);
            me.castSelf(53_421, triggered: true);
            me.sayOneOf(32_312, 32_313);
            steps.after(Step.reinforcements, 2.seconds);
            steps.every(Step.impale, 4.seconds, 6.seconds);
            steps.every(Step.watch, 3.seconds);
        }

        private void spawnDefenders(ref CreatureContext me)
        {
            const entry = threshold == 50 ? guardian : threshold == 25 ? venomancer : darter;
            surviving = 0;
            foreach (i; 0 .. 2)
            {
                Location at = chamber;
                at.x += i == 0 ? -13 : 13;
                at.y += 7;
                if (const actor = me.summon(entry, at, 0, me.victim))
                {
                    burrows ~= actor;
                    ++surviving;
                }
                at.y -= 16;
                if (const actor = me.summon(assassin, at, 27_000, me.victim))
                    attackers ~= actor;
            }
            if (!surviving)
                steps.after(Step.emerge, 2.seconds);
        }

        private void targetImpale(ref CreatureContext me)
        {
            EntityRef[5] players;
            const count = me.playersNear(65, players[]);
            if (!count)
                return;
            Location at;
            if (me.locationOf(players[me.random(cast(uint)count)], at))
                if (const mark = me.summon(impale, at, 7000))
                    attackers ~= mark;
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            foreach (ref actor; burrows)
                if (actor == e.summoned && actor)
                {
                    actor = EntityRef.init;
                    if (surviving && !--surviving)
                        steps.after(Step.emerge, 2.seconds);
                    return;
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.pound:
                me.castSpell(59_433);
                me.castSpell(59_432, me.victim, triggered: true);
                break;
            case Step.swarm:
                me.sayOneOf(32_314, 32_315, 32_316);
                me.castSelf(53_467);
                break;
            case Step.beetles:
                foreach (i; 0 .. 4)
                {
                    Location at = me.location;
                    at.x += (cast(int)i - 2) * 3;
                    if (const actor = me.summon(carrion, at, 19_000, me.victim))
                        attackers ~= actor;
                }
                break;
            case Step.impale: targetImpale(me); break;
            case Step.reinforcements: spawnDefenders(me); break;
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(70, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            case Step.emerge:
                underground = false;
                steps.clear();
                me.removeAura(me.self, 53_421);
                me.castSelf(53_500, triggered: true);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
                me.holdCombat(on: false);
                me.melee(on: true);
                me.combatMovement(on: true);
                me.zoneCombat();
                rotations();
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actors; [attackers, burrows])
                foreach (actor; actors)
                    if (actor)
                        me.despawn(actor);
            attackers = burrows = null;
            surviving = 0;
            underground = false;
            me.removeAura(me.self, 53_421);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_impale_target")
    struct ImpaleTarget
    {
        enum Step : ubyte { erupt }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(53_455, triggered: true);
            steps.after(Step.erupt, 3.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSelf(53_454, triggered: true); }
    }

    @creature("npc_wrath_anub_ar_assassin", "npc_wrath_anub_ar_guardian", "npc_wrath_anub_ar_venomancer",
        "npc_wrath_anub_ar_darter")
    struct CryptDefender
    {
        enum Step : ubyte { attack }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.self.entry == assassin)
                me.castSelf(53_611, triggered: true);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.attack, 3.seconds, 7.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            switch (me.self.entry)
            {
            case assassin: me.castSpell(52_540); break;
            case guardian: me.castSpell(53_618); break;
            case venomancer: me.castSpell(53_617); break;
            case darter: me.castSelf(59_349); break;
            default: break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}
