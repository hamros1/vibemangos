/// The Vault of Archavon's four watchers and the different hazards in their chambers.
module dmangos.content.vaultofarchavon;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.state : appended;

static if (isWotlk)
{
    private enum uint archavon = 31_125, emalon = 33_993, koralon = 35_013, toravon = 38_433;
    private enum uint tempest = 33_998, frozenOrb = 38_456;
    private enum uint stomp = 58_663, impale = 58_666, grip = 58_672, shards = 58_678, leap = 58_960;
    private enum uint stomp25 = 60_880, impale25 = 60_882;
    private enum uint overcharge = 64_218, overcharged = 64_217, chargedBlast = 64_219;
    private enum uint nova = 64_216, nova25 = 65_279, chain = 64_213, shock = 64_363;
    private enum uint fists = 66_725, mainFist = 66_765, offFist = 66_809;
    private enum uint breath = 66_665, cinder = 66_684, fury = 66_721;
    private enum uint whiteout = 72_034, freezingGround = 72_090, orbCall = 72_091;
    private enum Tag rosterLoss = tag!"archavon.tempest_fallen", chargeMinion = tag!"archavon.tempest_charged";
    private enum Tag orbit = tag!"archavon.orb_target", mode = tag!"archavon.mode";
    private enum uint[4] bosses = [archavon, emalon, koralon, toravon];
    private enum uint closureWarning = 65_124, wintergraspBattling = 3710, wintergraspNextBattle = 4354;
    private enum long warningSeconds = 15 * 60, closureSeconds = 10 * 60;

    immutable SpellRule[] spellRules = [
        SpellRule(stomp, effectChances: [0, 100, 100]), SpellRule(stomp25, effectChances: [0, 100, 100]),
        SpellRule(grip, explicitTargetEffects: 1), SpellRule(nova, pulsesOnCreature: true),
        SpellRule(chargedBlast, pulsesOnCreature: true),
        SpellRule(overcharge, pulsesOnCreature: false, explicitTargetEffects: 0b111),
        SpellRule(breath, pulsesOnCreature: true, explicitTargetEffects: 1),
        SpellRule(67_328, pulsesOnCreature: true, explicitTargetEffects: 1),
        SpellRule(66_681, pulsesOnCreature: true),
        SpellRule(whiteout, pulsesOnCreature: true), SpellRule(72_096, pulsesOnCreature: true),
        SpellRule(72_067, pulsesOnCreature: true), SpellRule(72_081, pulsesOnCreature: true),
        SpellRule(orbCall, effectChances: [0, 100, 100]), SpellRule(72_095, effectChances: [0, 100, 100]),
        SpellRule(mainFist, adjustsWeaponDamage: true), SpellRule(offFist, adjustsWeaponDamage: true),
        SpellRule(67_331, adjustsWeaponDamage: true), SpellRule(67_333, adjustsWeaponDamage: true),
    ];

    @instance("wrath_vault_of_archavon")
    struct Vault
    {
        private enum Step : ubyte { wintergrasp }
        private struct Defender
        {
            EntityRef creature;
            uint banishFlags;
        }

        @transient private Schedule!Step watch;
        @transient private bool warned;
        @appended private Defender[] defenders; // The flags this copy must clear when its owner changes during battle.

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == mode)
                copy.answer(copy.difficulty);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            import std.algorithm.mutation : remove;

            defenders = defenders.remove!(defender => defender.creature == e.creature);
            foreach (bit, boss; bosses)
                if (e.creature.entry == boss)
                {
                    copy.completeEncounter(cast(ubyte)bit);
                    copy.bindPlayers();
                    break;
                }
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            import std.algorithm.searching : canFind, countUntil;

            enum uint[] warders = [32_353, 34_015, 35_143, 38_482, tempest];
            if (!bosses[].canFind(e.creature.entry) && !warders.canFind(e.creature.entry))
                return;
            auto index = defenders.countUntil!(defender => defender.creature == e.creature);
            if (index < 0)
            {
                index = cast(ptrdiff_t) defenders.length;
                defenders ~= Defender(e.creature);
            }
            updateDefender(copy, defenders[index], timeBeforeBattle(copy) <= closureSeconds);
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            const remaining = timeBeforeBattle(copy);
            const warning = remaining > 0 && remaining <= warningSeconds;
            if (!watch.pending(Step.wintergrasp))
            {
                watch.every(Step.wintergrasp, 1.seconds);
                warned = warning;
            }
            if (warning && !copy.hasAura(e.player, closureWarning))
                copy.castSpell(e.player, closureWarning, e.player, triggered: true);
            else if (!warning && copy.hasAura(e.player, closureWarning))
                copy.removeAura(e.player, closureWarning);
        }

        void on(ref InstanceContext copy, Step step)
        {
            import std.algorithm.mutation : remove;

            const remaining = timeBeforeBattle(copy);
            defenders = defenders.remove!(defender => !copy.alive(defender.creature));
            foreach (ref defender; defenders)
                updateDefender(copy, defender, remaining <= closureSeconds);
            const warning = remaining > 0 && remaining <= warningSeconds;
            if (warning == warned)
                return;
            warned = warning;
            EntityRef[25] raiders;
            foreach (player; raiders[0 .. copy.players(raiders[])])
                if (warning)
                {
                    if (!copy.hasAura(player, closureWarning))
                        copy.castSpell(player, closureWarning, player, triggered: true);
                }
                else
                    copy.removeAura(player, closureWarning);
        }

        private long timeBeforeBattle(ref InstanceContext copy)
        {
            if (copy.outdoorPvpState(wintergraspBattling))
                return 0;
            const begins = copy.outdoorPvpState(wintergraspNextBattle);
            return begins ? long(begins) - copy.unixTime : long.max;
        }

        /// Patch 3.1's banish takes effect only after the watcher or warder is out of combat.
        private void updateDefender(ref InstanceContext copy, ref Defender defender, bool closed)
        {
            if (!copy.alive(defender.creature))
                return;
            if (closed && !copy.fighting(defender.creature))
            {
                enum uint banish = UnitFlag.notAttackable | UnitFlag.uninteractible | UnitFlag.stunned;
                const missing = banish & ~copy.unitFlagsOf(defender.creature);
                if (missing && copy.unitFlags(defender.creature, missing) == ActionResult.ok)
                    defender.banishFlags |= missing;
            }
            else if (!closed && defender.banishFlags)
            {
                copy.unitFlags(defender.creature, defender.banishFlags, set: false);
                defender.banishFlags = 0;
            }
        }
    }

    @creature("boss_wrath_archavon_the_stone_watcher")
    struct StoneWatcher
    {
        enum Step : ubyte { shards, leap, stomp, impale, release, berserk }
        Schedule!Step steps;
        EntityRef gripped;
        bool large;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            large = (me.askDungeon(mode) & 1) != 0;
            me.zoneCombat();
            steps.every(Step.shards, 10.seconds, 18.seconds);
            steps.every(Step.leap, 18.seconds, 30.seconds);
            steps.every(Step.stomp, 36.seconds, 45.seconds);
            steps.after(Step.berserk, 300.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.shards:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(shards, target);
                break;
            case Step.leap:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.sayText(33_085, target); // "%s lunges for $n!"
                    me.castSpell(leap, target);
                }
                break;
            case Step.stomp:
                gripped = me.victim;
                me.castSpell(large ? stomp25 : stomp, gripped);
                if (me.alive(gripped))
                    me.castAs(gripped, grip, me.self, triggered: true);
                steps.after(Step.impale, 2.seconds);
                steps.after(Step.release, 8.seconds);
                break;
            case Step.impale:
                if (me.alive(gripped))
                    me.castSpell(large ? impale25 : impale, gripped);
                break;
            case Step.release: release(me); break;
            case Step.berserk:
                me.sayText(34_057); // "%s goes into a berserker rage!"
                me.castSelf(47_008, triggered: true);
                break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            release(me);
        }

        private void release(ref CreatureContext me)
        {
            me.removeAura(me.self, grip);
            gripped = EntityRef.init;
        }
    }

    /// Rock Shards: every tenth of a second a shard from each fist, at the one he faces and any within five yards.
    @spell("spell_wrath_archavon_rock_shards") @spellIds(shards)
    struct RockShards
    {
        enum uint leftShard = 58_695, rightShard = 58_696;

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            s.consume();
            foreach (shard; [leftShard, rightShard])
                s.castSpell(e.caster, shard, e.target);
        }
    }

    @creature("boss_wrath_emalon_the_storm_watcher")
    struct StormWatcher
    {
        enum Step : ubyte { roster, lightning, nova, charge, berserk }
        Schedule!Step steps;
        EntityRef[4] storm;
        bool large;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.roster, 500.msecs); }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            large = (me.askDungeon(mode) & 1) != 0;
            me.zoneCombat();
            fillRoster(me);
            foreach (minion; storm)
                if (minion && me.victim)
                    me.attack(minion, me.victim);
            steps.every(Step.lightning, 8.seconds, 15.seconds);
            steps.every(Step.nova, 20.seconds, 25.seconds);
            steps.every(Step.charge, 45.seconds);
            steps.after(Step.berserk, 360.seconds);
        }

        private void fillRoster(ref CreatureContext me)
        {
            foreach (i, ref minion; storm)
                if (!minion || !me.alive(minion))
                {
                    Location at = me.location;
                    at.x += (i & 1) ? 9 : -9;
                    at.y += (i & 2) ? 7 : -7;
                    minion = me.summon(tempest, at, 0, me.victim);
                    if (me.inCombat && minion)
                        me.sayText(34_043); // "A Tempest Minion appears to defend Emalon!"
                }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == rosterLoss)
                steps.after(Step.roster, 5.seconds);
        }

        private void charge(ref CreatureContext me)
        {
            fillRoster(me);
            EntityRef[4] ready;
            uint n;
            foreach (minion; storm)
                if (minion && me.alive(minion))
                    ready[n++] = minion;
            if (n)
            {
                const target = ready[me.random(n)];
                me.sayText(34_511); // "%s overcharges a Tempest Minion!"
                me.castSpell(overcharge, target, triggered: true);
                me.signal(target, chargeMinion);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.roster: fillRoster(me); break;
            case Step.lightning:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(chain, player);
                break;
            case Step.nova: me.castSelf(large ? nova25 : nova); break;
            case Step.charge: charge(me); break;
            case Step.berserk:
                me.sayText(34_057); // "%s goes into a berserker rage!"
                me.castSelf(26_662, triggered: true);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (ref minion; storm)
            {
                if (minion)
                    me.despawn(minion);
                minion = EntityRef.init;
            }
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            steps.after(Step.roster, 500.msecs);
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_tempest_minion")
    struct Tempest
    {
        enum Step : ubyte { shock, stack }
        Schedule!Step steps;
        ubyte stacks;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.shock, 8.seconds); }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != chargeMinion || e.from.entry != emalon)
                return;
            me.setOwnHealth(me.maxHealth());
            stacks = 0;
            steps.every(Step.stack, 2.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.shock)
                me.castSpell(shock);
            else if (++stacks >= 10)
            {
                me.castSelf(chargedBlast, triggered: true);
                lost(me);
                me.despawn(1000);
                steps.clear();
            }
            else if (!me.hasAura(me.self, overcharged) || stacks > 1)
                me.castSelf(overcharged, triggered: true);
        }
        private void lost(ref CreatureContext me)
        {
            if (const watcher = me.creatureNearby(emalon, 90))
                me.signal(watcher, rosterLoss);
        }
        void on(ref CreatureContext me, const ref Died e) { lost(me); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("boss_wrath_koralon_the_flame_watcher")
    struct FlameWatcher
    {
        enum Step : ubyte { breath, cinders, fury, fists, fistHit }
        Schedule!Step steps;
        bool alternate;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.breath, 16.seconds, 40.seconds);
            steps.every(Step.cinders, 10.seconds, 22.seconds);
            steps.every(Step.fury, 20.seconds);
            steps.every(Step.fists, 45.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath: me.castSelf(breath); break;
            case Step.cinders:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(cinder, target);
                break;
            case Step.fury: me.castSelf(fury, triggered: true); break;
            case Step.fists:
                me.castSelf(fists, triggered: true);
                steps.every(Step.fistHit, 1.seconds, 2.seconds);
                break;
            case Step.fistHit:
                if (!me.hasAura(me.self, fists) && !me.hasAura(me.self, 68_161))
                    steps.cancel(Step.fistHit);
                else
                {
                    alternate = !alternate;
                    me.castSpell(alternate ? mainFist : offFist);
                }
                break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    /// The Flame Warders before Koralon: his fists, for fifteen seconds at a time, and Lava Burst between them.
    @creature("npc_wrath_flame_warder")
    struct FlameWarder
    {
        enum Step : ubyte { burst, fists, fistHit }
        enum uint warderFists = 66_808, warderFists25 = 68_160, lavaBurst = 66_813, lavaBurst25 = 67_330;
        Schedule!Step steps;
        bool larger, alternate;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            larger = me.askDungeon(mode) != 0;
            steps.every(Step.burst, 5.seconds, 15.seconds);
            steps.every(Step.fists, 10.seconds, 35.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.burst:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(larger ? lavaBurst25 : lavaBurst, target);
                break;
            case Step.fists:
                me.castSelf(larger ? warderFists25 : warderFists);
                steps.every(Step.fistHit, 2500.msecs, 2.seconds);
                break;
            case Step.fistHit:
                if (!me.hasAura(me.self, warderFists) && !me.hasAura(me.self, warderFists25))
                    return steps.cancel(Step.fistHit);
                alternate = !alternate;
                me.castSpell(alternate ? mainFist : offFist);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @spell("spell_vault_meteor_fists")
    @spellIds(mainFist, offFist, 67_331, 67_333)
    struct MeteorFists
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            EntityRef[25] nearby;
            const n = s.playersNear(e.target, 10, nearby[]);
            if (n > 1)
            {
                const each = cast(int)(e.value / n);
                s.setAmount(each);
                foreach (player; nearby[0 .. n])
                    if (player != e.target)
                        s.damage(player, cast(uint)each);
            }
        }
    }

    @creature("boss_wrath_toravon_the_ice_watcher")
    struct IceWatcher
    {
        enum Step : ubyte { frost, whiteout, orbs }
        Schedule!Step steps;
        EntityRef[] hazards;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.castSelf(71_993, triggered: true);
            steps.every(Step.frost, 12.seconds, 22.seconds);
            steps.every(Step.whiteout, 22.seconds, 40.seconds);
            steps.every(Step.orbs, 10.seconds, 38.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.frost:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(freezingGround, target);
                break;
            case Step.whiteout: me.castSelf(whiteout); break;
            case Step.orbs: placeOrbs(me); break;
            }
        }
        private void placeOrbs(ref CreatureContext me)
        {
            me.castSelf(orbCall, triggered: true);
            EntityRef[25] nearby;
            size_t choices = me.playersNear(75, nearby[]);
            foreach (_; 0 .. ((me.askDungeon(mode) & 1) ? 3 : 1))
            {
                if (!choices)
                    return;
                const i = me.random(cast(uint)choices);
                const target = nearby[i];
                nearby[i] = nearby[--choices];
                Location at;
                if (me.locationOf(target, at))
                {
                    at.x += 8;
                    if (const orb = me.summon(frozenOrb, at, 27_000))
                    {
                        hazards ~= orb;
                        me.signal(orb, orbit, cast(int)target.guid);
                    }
                }
            }
        }
        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (orb; hazards)
                me.despawn(orb);
            hazards = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_frozen_orb")
    struct FrozenOrb
    {
        enum Step : ubyte { follow }
        Schedule!Step steps;
        EntityRef target;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.castSelf(72_067, triggered: true);
            me.castSelf(72_081, triggered: true);
            steps.every(Step.follow, 500.msecs);
        }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == orbit && e.from.entry == toravon)
                target = EntityRef(cast(uint)e.value);
        }
        void on(ref CreatureContext me, Step step)
        {
            Location at;
            if (me.alive(target) && me.locationOf(target, at))
                me.moveTo(at, 1, run: false);
        }
    }
}
