/// Utgarde Keep's prison, paired champions, and two-stage Ingvar encounter.
module dmangos.content.utgardekeep;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, Feats;

    private enum uint keleseth = 23_953, ingvar = 23_954, risen = 23_980, tomb = 23_965, skeleton = 23_970;
    private enum uint skarvald = 24_200, dalronn = 24_201, skarvaldGhost = 27_390, dalronnGhost = 27_389;
    private enum uint annhylde = 24_068;
    private enum uint boneArmor = 59_386;
    private enum uint frostPrison = 42_672, prisonChannel = 48_400;
    private enum Tag prisoner = tag!"utgarde.tomb_player", engagePair = tag!"utgarde.linked_pull";
    private enum Tag partnerLethal = tag!"utgarde.linked_first_lethal";
    private enum Tag partnerReady = tag!"utgarde.linked_death_allowed";
    private enum Tag partnerReset = tag!"utgarde.linked_reset", wakePartner = tag!"utgarde.linked_wake";
    private enum Tag mode = tag!"utgarde.difficulty", fallenIngvar = tag!"utgarde.ingvar_fallen";
    private enum Tag resetIngvar = tag!"utgarde.ingvar_reset";

    immutable SpellRule[] spellRules = [
        SpellRule(42_708, pulsesOnCreature: true), SpellRule(42_729, pulsesOnCreature: true),
        SpellRule(42_750, pulsesOnCreature: true),
        SpellRule(42_857, explicitTargetEffects: 1), SpellRule(boneArmor, explicitTargetEffects: 1),
        SpellRule(prisonChannel, explicitTargetEffects: 0b11),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(keleseth, aggro: [22_736], kill: [29_591], death: [29_592]),
        VoiceRule(skarvald, aggro: [29_531], kill: [29_532]),
        VoiceRule(dalronn, kill: [29_526]), // (he answers his brother's challenge a little later)
        VoiceRule(ingvar, aggro: [29_974], kill: [29_978]),
        VoiceRule(risen, aggro: [29_977], kill: [29_975], death: [29_979]),
    ];

    @instance("wrath_utgarde_keep")
    struct Keep
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        private ubyte completed;
        @transient EntityRef prince, firstChampion, secondChampion, plunderer, firstFallen, ghost, ranger;

        /// To the Horde's first comes Dark Ranger Marrah, who wants Ingvar dead; she walks in by her rules.
        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            enum uint marrah = 24_137;
            if (ranger || !copy.horde(e.player))
                return;
            ranger = copy.summon(marrah, Location(207.48, -68.8411, 23.8547, 3.33358));
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            switch (e.creature.entry)
            {
            case keleseth: prince = e.creature; break;
            case skarvald: firstChampion = e.creature; break;
            case dalronn: secondChampion = e.creature; break;
            case ingvar:
                plunderer = e.creature;
                if (completed & 4)
                    copy.despawn(plunderer);
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == resetIngvar && e.from.entry == risen && plunderer)
            {
                copy.signal(plunderer, resetIngvar);
                return;
            }
            if (e.from != firstChampion && e.from != secondChampion)
                return;
            if (e.id == engagePair)
            {
                const partner = e.from == firstChampion ? secondChampion : firstChampion;
                if (const player = copy.victimOf(e.from))
                    copy.attack(partner, player);
            }
            else if (e.id == partnerLethal)
                championFell(copy, e.from, EntityRef(cast(uint)e.value));
            else if (e.id == partnerReset && firstFallen)
            {
                const resting = firstFallen;
                firstFallen = EntityRef.init;
                if (ghost)
                    copy.despawn(ghost);
                ghost = EntityRef.init;
                copy.signal(resting, wakePartner);
            }
        }

        private void championFell(ref InstanceContext copy, EntityRef who, EntityRef attacker)
        {
            if (firstFallen)
            {
                if (firstFallen == who)
                    return;
                const resting = firstFallen;
                firstFallen = EntityRef.init;
                copy.signal(who, partnerReady);
                copy.signal(resting, partnerReady);
                copy.defeatCreature(resting, attacker ? attacker : copy.anyPlayer());
                if (ghost)
                    copy.despawn(ghost);
                ghost = EntityRef.init;
                return;
            }
            firstFallen = who;
            Location at;
            if (copy.locationOf(who, at))
                ghost = copy.summon(who == firstChampion ? skarvaldGhost : dalronnGhost, at, 0, attacker ? attacker
                    : copy.anyPlayer());
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature == prince)
            {
                completed |= 1;
                copy.completeEncounter(0);
            }
            else if (e.creature == firstChampion || e.creature == secondChampion)
            {
                if (firstChampion && secondChampion && !copy.alive(firstChampion) && !copy.alive(secondChampion))
                {
                    completed |= 2;
                    copy.completeEncounter(1);
                    copy.bindPlayers();
                }
            }
            else if (e.creature.entry == risen)
            {
                completed |= 4;
                if (plunderer)
                    copy.despawn(plunderer);
                copy.completeEncounter(2);
                copy.bindPlayers();
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == mode)
                copy.answer(copy.difficulty);
        }
    }

    @creature("npc_wrath_vrykul_skeleton")
    struct VrykulSkeleton
    {
        enum Step : ubyte { weaken, rise }
        Schedule!Step steps;
        bool fallen;
        EntityRef enemy;

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.weaken, 7.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after || fallen)
                return;
            fallen = true;
            enemy = e.attacker;
            me.interrupt();
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
            me.castSelf(29_266, triggered: true);
            steps.cancel(Step.weaken);
            steps.after(Step.rise, between(me, 17_000, 19_000));
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.weaken)
            {
                const heroic = (me.askDungeon(mode) & 1) != 0;
                me.castSpell(heroic ? 59_397 : 42_702);
                if (heroic && me.random(2))
                    if (const master = me.creatureNearby(keleseth, 30))
                        me.castSpell(boneArmor, master, triggered: true);
            }
            else
            {
                fallen = false;
                me.sayText(26_607); // "%s rises from the floor!"
                me.removeAura(me.self, 29_266);
                me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.setOwnHealth(me.maxHealth());
                me.combatMovement(on: true);
                me.melee(on: true);
                me.holdCombat(on: false);
                if (me.alive(enemy))
                    me.attack(enemy);
                steps.every(Step.weaken, 3.seconds, 12.seconds);
            }
        }
    }

    @creature("npc_wrath_prince_keleseth")
    struct Prince
    {
        enum uint onTheRocks = 7231; // the criterion: no frost tomb shattered
        enum Step : ubyte { bolt, tomb, skeletons }
        Schedule!Step steps;
        EntityRef[] servants;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, onTheRocks);
            steps.every(Step.bolt, 4.seconds, 7.seconds);
            steps.every(Step.tomb, 14.seconds, 23.seconds);
            steps.after(Step.skeletons, 5.seconds); // once: they rise again by themselves
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bolt: me.castSpell(43_667); break;
            case Step.tomb:
                const farther = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                const player = farther ? farther : me.victim;
                Location at;
                if (player && me.locationOf(player, at))
                {
                    me.sayText(22_734);
                    me.sayText(27_152, player); // "%s casts Frost Tomb on $n."
                    me.castSpell(frostPrison, player, triggered: true);
                    if (const ice = me.summon(tomb, at, 22_000))
                    {
                        servants ~= ice;
                        me.signal(ice, prisoner, cast(int)player.guid);
                    }
                }
                break;
            case Step.skeletons:
                me.sayText(22_729);
                foreach (i; 0 .. 5)
                {
                    Location at = me.location;
                    at.x += (i - 2) * 2;
                    at.y += 12;
                    if (const undead = me.summon(skeleton, at, 0, me.victim))
                        servants ~= undead;
                }
                break;
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone && e.summoned.entry == tomb)
                me.signalDungeon(featLost, onTheRocks);
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; servants)
                me.despawn(actor);
            servants = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_frost_tomb")
    struct FrostTomb
    {
        EntityRef victim;
        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == prisoner && e.from.entry == keleseth)
            {
                victim = EntityRef(cast(uint)e.value);
                me.castSpell(prisonChannel, victim, triggered: true);
            }
        }
        private void free(ref CreatureContext me)
        {
            if (victim)
            {
                me.removeAura(victim, frostPrison);
                me.removeAura(victim, prisonChannel);
            }
        }
        void on(ref CreatureContext me, const ref Died e) { free(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { free(me); }
    }

    @creature("npc_wrath_skarvald_the_constructor", "npc_wrath_dalronn_the_controller")
    struct KeepChampion
    {
        enum Step : ubyte { primary, secondary, heroic, retort, enrage }
        Schedule!Step steps;
        bool caster, ghost, pretending, finishing;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            caster = me.self.entry == dalronn || me.self.entry == dalronnGhost;
            ghost = me.self.entry == dalronnGhost || me.self.entry == skarvaldGhost;
            if (ghost)
            {
                me.castSelf(22_650, triggered: true);
                me.unitFlags(UnitFlag.uninteractible);
            }
            else
                me.deathPrevention(on: true);
        }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            if (!ghost)
                me.signalDungeon(engagePair);
            if (caster && !ghost)
                steps.after(Step.retort, 5.seconds);
            steps.every(Step.primary, 4.seconds, caster ? 5.seconds : 13.seconds);
            steps.every(Step.secondary, 11.seconds, 16.seconds);
            if (caster && (me.askDungeon(mode) & 1))
                steps.every(Step.heroic, 16.seconds, 22.seconds);
            if (!caster && !ghost)
                steps.every(Step.enrage, 15.seconds, 20.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.primary: me.castSpell(caster ? 43_649 : 43_651); break;
            case Step.secondary: me.castSpell(caster ? 43_650 : 48_583); break;
            case Step.heroic: me.castSelf(52_611); break;
            case Step.enrage: me.castSelf(48_193); break;
            case Step.retort: me.sayText(29_527); break;
            }
        }
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!ghost && !pretending && e.after == 0)
            {
                // (or a pet's blow)
                me.signalDungeon(partnerLethal, e.attacker.isPlayer ? cast(int)e.attacker.guid : 0);
                if (!finishing)
                {
                    pretending = true;
                    me.sayText(caster ? 29_530 : 29_535); // he who falls first
                    const other = me.creatureNearby(caster ? skarvald : dalronn, 100);
                    if (other)
                        me.sayAs(other, caster ? 29_533 : 29_528); // and what the other thinks of it
                    me.holdCombat(on: true);
                    me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
                    me.castSelf(29_266, triggered: true);
                    me.melee(on: false);
                    me.combatMovement(on: false);
                    steps.clear();
                }
            }
        }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == partnerReady)
            {
                if (!pretending)
                    me.sayText(caster ? 29_529 : 29_534); // he who falls last
                finishing = true;
                me.holdCombat(on: false);
                me.removeAura(me.self, 29_266);
                me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.deathPrevention(on: false);
            }
            else if (e.id == wakePartner)
            {
                me.holdCombat(on: false);
                me.evade();
            }
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            if (!ghost)
            {
                pretending = finishing = false;
                me.removeAura(me.self, 29_266);
                me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.deathPrevention(on: true);
                me.signalDungeon(partnerReset);
            }
        }
    }

    @creature("npc_wrath_ingvar_the_plunderer")
    struct Ingvar
    {
        enum Step : ubyte { heavy, roar, special, woe, rise, watch }
        Schedule!Step steps;
        bool undead, fallen, heroic;
        EntityRef caller, target;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            undead = me.self.entry == risen;
            me.deathPrevention(on: !undead);
        }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            heroic = (me.askDungeon(mode) & 1) != 0;
            me.zoneCombat();
            steps.every(Step.heavy, 7.seconds, 11.seconds);
            steps.every(Step.roar, undead ? 1.msecs : 12.seconds, 17.seconds); // (risen, he roars at once)
            steps.every(Step.special, 15.seconds, 22.seconds);
            if (undead)
                steps.every(Step.woe, 10.seconds, 14.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (undead || fallen || e.after != 0)
                return;
            fallen = true;
            target = me.victim;
            steps.clear();
            me.holdCombat(on: true);
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.sayText(29_976);
            me.castSelf(42_795, triggered: true);
            Location at = me.location;
            at.z += 8;
            caller = me.summon(annhylde, at, 20_000);
            if (caller)
                me.signal(caller, fallenIngvar);
            steps.after(Step.rise, 12.seconds);
            steps.every(Step.watch, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.heavy: me.castSpell(undead ? (heroic ? 59_709 : 42_723) : 42_669); break;
            case Step.roar:
                me.sayText(14_029); // "%s roars!"
                me.castSelf(undead ? (heroic ? 59_734 : 42_729) : (heroic ? 59_708 : 42_708)); break;
            case Step.special:
                if (undead)
                {
                    if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                        me.castSpell(42_748, player);
                }
                else
                    me.castSelf(42_705, triggered: true);
                break;
            case Step.woe: me.castSpell(heroic ? 59_735 : 42_730); break; // (`spell_wrath_ingvar_woe_strike`)
            case Step.rise:
                if (caller)
                    me.despawn(caller);
                if (!me.summon(risen, me.location, 0, target))
                    steps.after(Step.rise, 1.seconds);
                break;
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(75, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (!undead && e.id == resetIngvar && fallen)
            {
                me.holdCombat(on: false);
                me.evade();
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            if (undead)
            {
                me.signalDungeon(resetIngvar);
                me.despawn(1);
                return;
            }
            if (caller)
                me.despawn(caller);
            caller = target = EntityRef.init;
            fallen = false;
            me.removeAura(me.self, 42_795);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.deathPrevention(on: true);
            me.combatMovement(on: true);
            me.melee(on: true);
        }
    }

    @creature("npc_wrath_annhylde_the_caller")
    struct Annhylde
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == fallenIngvar && e.from.entry == ingvar)
            {
                me.reactState(Reaction.passive);
                me.flying(on: true);
                me.castSpell(42_857, e.from);
                me.sayText(29_980);
            }
        }
    }

    @creature("npc_wrath_ingvar_shadow_axe")
    struct ShadowAxe
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible);
            me.castSelf(42_750, triggered: true);
        }
    }
}
