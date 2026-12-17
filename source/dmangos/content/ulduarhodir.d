/// Hodir, the expedition's frozen helpers, and the shelter from Flash Freeze.
module dmangos.content.ulduarhodir;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.ulduarfeats : UlduarFeat;
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarkologarn : kologarnState;

    package enum uint hodirEntry = 32_845;
    package enum Tag hodirState = tag!"ulduar.hodir", hodirRare = tag!"ulduar.hodir_rare_cache";
    package enum Tag prepareHodir = tag!"ulduar.hodir_prepare";
    private enum Tag awakenHelper = tag!"ulduar.hodir_helper_awaken", freePrisoner = tag!"ulduar.hodir_ice_broken";
    private enum uint helperPrison = 32_938, raidPrison = 32_926, icicleEntry = 33_169, packedIcicle = 33_173;
    private enum uint snowdrift = 194_173, campfire = 33_342, campfireObject = 194_300;
    private enum uint coldStack = 62_039, bitingDamage = 62_188, frozenPrison = 64_175, freeze = 62_469;
    private enum uint iceVisual = 63_354, flash = 61_968, flashKill = 62_226;
    private enum uint iceShards = 62_457, packedIceShards = 65_370;
    private enum uint toastyFire = 62_823, starlight = 62_807, stormCloud = 62_797, greatHeal = 62_809;
    private enum uint meltIce = 64_528, dispelMagic = 63_499;
    private enum uint[2] blows = [62_478, 63_512], storm = [65_123, 65_133];
    private enum uint[8] alliance = [32_897, 33_325, 33_328, 32_893, 33_326, 32_901, 32_900, 33_327];
    private enum uint[8] horde = [32_948, 32_941, 33_332, 33_331, 33_330, 33_333, 32_950, 32_946];
    private immutable Location[8] helperStations = [
        Location(1983.75f, -243.36f, 432.767f, 1.57f), Location(1999.90f, -230.49f, 432.767f, 1.57f),
        Location(2010.06f, -243.45f, 432.767f, 1.57f), Location(2021.12f, -236.65f, 432.767f, 1.57f),
        Location(2028.10f, -244.66f, 432.767f, 1.57f), Location(2014.18f, -232.80f, 432.767f, 1.57f),
        Location(1992.90f, -237.54f, 432.767f, 1.57f), Location(1976.60f, -233.53f, 432.767f, 1.57f),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(hodirEntry, aggro: [34_336], kill: [34_337, 34_338]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(blows[0], pulsesOnCreature: true), SpellRule(blows[1], pulsesOnCreature: true),
        SpellRule(flash, effectChances: [0, 0, 100]), SpellRule(dispelMagic, explicitTargetEffects: 1),
    ];

    @creature("boss_wrath_hodir")
    struct Hodir
    {
        enum Step : ubyte { cold, icicles, freeze, blows, warning, snow, flash, rareExpired, victory, thanks, bye, berserk }
        struct Prisoner { EntityRef victim, prison; }
        struct Chill { EntityRef player; Location last; ubyte stacks; }
        Schedule!Step steps;
        Prisoner[] prisoners;
        Chill[] raidChill;
        EntityRef[] helpers;
        EntityRef[] falling;
        Location[] shelters;
        bool prepared, tribe, rare, finished;
        ubyte mode;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == prepareHodir && !prepared && !finished)
                setHelpers(me, e.value != 0);
            else if (e.id == freePrisoner)
                releasePrisoner(me, e.from, EntityRef(cast(uint) e.value));
        }

        private void setHelpers(ref CreatureContext me, bool hordeRaid)
        {
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            prepared = true;
            tribe = hordeRaid;
            foreach (i; 0 .. (mode ? 8 : 4))
            {
                const entry = tribe ? horde[i] : alliance[i];
                if (const helper = me.summon(entry, helperStations[i]))
                {
                    helpers ~= helper;
                    if (const cage = me.summon(helperPrison, helperStations[i]))
                    {
                        me.castAs(helper, frozenPrison, helper, triggered: true);
                        prisoners ~= Prisoner(helper, cage);
                    }
                }
            }
        }

        private void releasePrisoner(ref CreatureContext me, EntityRef prison, EntityRef breaker)
        {
            import std.algorithm.mutation : remove;

            foreach (i, ref captive; prisoners)
                if (captive.prison == prison)
                {
                    const victim = captive.victim;
                    prisoners = prisoners.remove(i);
                    me.removeAura(victim, frozenPrison);
                    if (victim.isCreature)
                    {
                        me.signal(victim, awakenHelper);
                        if (!me.inCombat && breaker.isPlayer)
                            me.attack(breaker);
                    }
                    return;
                }
        }

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (finished || me.askDungeon(kologarnState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            if (!prepared)
                setHelpers(me, hordeRaid: false);
            rare = true;
            me.signalDungeon(hodirState, EncounterState.inProgress);
            me.zoneCombat();
            steps.every(Step.cold, 1.seconds);
            steps.every(Step.icicles, 5.seconds);
            steps.every(Step.freeze, 15.seconds, 21.seconds);
            steps.every(Step.blows, 60.seconds, 65.seconds);
            steps.every(Step.warning, 45.seconds, 55.seconds);
            steps.after(Step.rareExpired, 180.seconds);
            steps.after(Step.berserk, 480.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!finished && e.after == 0 && me.inCombat)
            {
                finished = true;
                steps.clear();
                steps.after(Step.victory, 1.msecs);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.cold: coldPulse(me); break;
            case Step.icicles: placeIce(me, snowy: false); break;
            case Step.freeze:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(freeze, player);
                break;
            case Step.blows:
                me.sayText(33_313); // "%s gains Frozen Blows!"
                me.castSelf(blows[mode], triggered: true);
                break;
            case Step.warning:
                shelters = null;
                placeIce(me, snowy: true);
                steps.after(Step.snow, 3.seconds);
                steps.after(Step.flash, 9.seconds);
                me.interrupt();
                me.sayText(34_339); // "Winds of the north consume you!"
                me.sayText(33_314); // "%s begins to cast Flash Freeze!"
                me.castSelf(flash); // the nine seconds of its cast
                break;
            case Step.snow:
                foreach (at; shelters)
                    me.summonObject(snowdrift, at, 13);
                break;
            case Step.flash: freezeExposed(me); break;
            case Step.rareExpired:
                rare = false;
                me.sayText(33_323); // "%s shatters the Rare Cache of Hodir!"
                break;
            case Step.victory:
                freeEveryone(me);
                me.signalDungeon(hodirRare, rare ? 1 : 0);
                me.signalDungeon(hodirState, EncounterState.done);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                me.reactState(Reaction.passive);
                me.evade();
                steps.after(Step.thanks, 7.seconds);
                steps.after(Step.bye, 20.seconds);
                break;
            case Step.thanks: me.sayText(33_484); break; // "I... I am released from his grasp... at last."
            case Step.bye: me.despawn(); break;
            case Step.berserk:
                me.sayText(34_340); // "ENOUGH! This ends now!"
                me.castSelf(47_008, triggered: true);
                break;
            }
        }

        private void coldPulse(ref CreatureContext me)
        {
            import std.algorithm.searching : countUntil;

            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
            {
                Location at;
                if (!me.locationOf(player, at))
                    continue;
                auto i = raidChill.countUntil!(c => c.player == player);
                if (i < 0)
                {
                    raidChill ~= Chill(player, at);
                    i = raidChill.length - 1;
                }
                auto chill = &raidChill[i];
                if (at.distanceSq2d(chill.last) > 0.8f * 0.8f || warm(me, at))
                {
                    if (chill.stacks)
                        --chill.stacks;
                    me.removeAura(player, coldStack);
                    foreach (j; 0 .. chill.stacks)
                        me.castAs(player, coldStack, player, triggered: true);
                }
                else
                {
                    if (chill.stacks < 9)
                    {
                        ++chill.stacks;
                        me.castAs(player, coldStack, player, triggered: true);
                        if (chill.stacks == 3)
                            me.signalDungeon(featMark, UlduarFeat.chilled);
                    }
                    me.castCustom(player, bitingDamage, player, [200 << chill.stacks, 0, 0]);
                }
                chill.last = at;
            }
        }

        private bool warm(ref CreatureContext me, Location at)
        {
            EntityRef[12] fires;
            foreach (fire; fires[0 .. me.creaturesNearby(campfire, 100, fires[])])
            {
                Location around;
                if (me.locationOf(fire, around) && around.distanceSq(at) <= 8 * 8)
                    return true;
            }
            return false;
        }

        private void placeIce(ref CreatureContext me, bool snowy)
        {
            EntityRef[25] targets;
            auto count = me.playersNear(95, targets[]);
            const drops = snowy ? (mode ? 3 : 2) : 1;
            foreach (i; 0 .. drops)
            {
                if (!count)
                    break;
                const pick = me.random(cast(uint) count);
                const player = targets[pick];
                targets[pick] = targets[--count];
                Location at;
                if (!me.locationOf(player, at))
                    continue;
                if (snowy)
                    shelters ~= at;
                if (const piece = me.summon(snowy ? packedIcicle : icicleEntry, at, 7000))
                    falling ~= piece;
            }
        }

        private void freezeExposed(ref CreatureContext me)
        {
            import std.algorithm.searching : canFind;

            foreach (helper; helpers)
            {
                Location at;
                if (!me.alive(helper) || me.hasAura(helper, frozenPrison) || !me.locationOf(helper, at)
                    || shelters.canFind!(spot => spot.distanceSq(at) < 6 * 6))
                    continue;
                if (const cage = me.summon(helperPrison, at))
                {
                    me.castAs(helper, frozenPrison, helper, triggered: true);
                    prisoners ~= Prisoner(helper, cage);
                }
            }
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
            {
                Location at;
                if (!me.locationOf(player, at) || shelters.canFind!(spot => spot.distanceSq(at) < 6 * 6))
                    continue;
                me.signalDungeon(featMark, UlduarFeat.frozenRaider);
                if (me.hasAura(player, frozenPrison))
                    me.castAs(player, flashKill, player, triggered: true);
                else if (const cage = me.summon(raidPrison, at, 30_000))
                {
                    me.castAs(player, frozenPrison, player, triggered: true);
                    prisoners ~= Prisoner(player, cage);
                }
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (finished)
                return;
            steps.clear();
            freeEveryone(me);
            foreach (helper; helpers)
                me.despawn(helper);
            helpers = null;
            if (prepared)
                setHelpers(me, tribe);
            me.signalDungeon(hodirState, EncounterState.notStarted);
        }

        private void freeEveryone(ref CreatureContext me)
        {
            auto activePrisoners = prisoners;
            prisoners = null;
            foreach (captive; activePrisoners)
            {
                me.removeAura(captive.victim, frozenPrison);
                me.despawn(captive.prison);
            }
            foreach (chill; raidChill)
                me.removeAura(chill.player, coldStack);
            foreach (icicle; falling)
                me.despawn(icicle);
            falling = null;
            raidChill = null;
            shelters = null;
        }
    }

    private mixin template IcePrison()
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.castSelf(iceVisual, triggered: true);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (const boss = me.creatureNearby(hodirEntry, 110))
                me.signal(boss, freePrisoner, cast(int) e.killer.guid);
        }

        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            if (const boss = me.creatureNearby(hodirEntry, 110))
                me.signal(boss, freePrisoner);
        }
    }

    @creature("npc_wrath_hodir_player_ice_prison")
    struct PlayerPrison { mixin IcePrison; }

    @creature("npc_wrath_hodir_friendly_ice_prison")
    struct HelperPrison { mixin IcePrison; }

    /// One of the helpers: `spell` for the raid now and then, and between them `bolt` at Hodir.
    private mixin template Helper(uint spell, uint bolt)
    {
        enum Step : ubyte { help, attack }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Died e) { me.signalDungeon(featMark, UlduarFeat.helperDied); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == awakenHelper && e.from.entry == hodirEntry)
            {
                steps.every(Step.help, 1.seconds, 14.seconds);
                steps.every(Step.attack, 3.seconds, 4.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(hodirState) != EncounterState.inProgress || me.hasAura(me.self, frozenPrison))
                return;
            EntityRef[25] nearby;
            const count = me.playersNear(50, nearby[]);
            if (step == Step.attack)
            {
                if (!me.casting && !free(me, nearby[0 .. count]))
                    if (const boss = me.creatureNearby(hodirEntry, 60))
                        me.castSpell(bolt, boss);
                return;
            }
            if (!count)
                return;
            const target = nearby[me.random(cast(uint) count)];
            static if (spell == toastyFire)
            {
                Location at;
                if (me.locationOf(target, at))
                {
                    me.summon(campfire, at, 24_000);
                    me.summonObject(campfireObject, at, 24);
                }
            }
            else static if (spell == stormCloud)
                me.castSpell(storm[me.askDungeon(raidMode) & 1], target, triggered: true);
            else
                me.castSpell(spell, target, triggered: true);
        }

        /// A priest takes Freeze off a player, a mage melts a player's block of ice: whether there was one.
        private bool free(ref CreatureContext me, const EntityRef[] players)
        {
            static if (spell == greatHeal)
            {
                foreach (player; players)
                    if (me.hasAura(player, freeze))
                        return me.castSpell(dispelMagic, player, triggered: true) == ActionResult.ok;
            }
            else static if (spell == toastyFire)
            {
                if (const block = me.creatureNearby(raidPrison, 45))
                    return me.castSpell(meltIce, block) == ActionResult.ok;
            }
            return false;
        }
    }

    @creature("npc_wrath_hodir_frozen_mages")
    struct Mage { mixin Helper!(toastyFire, 61_909); }

    @creature("npc_wrath_hodir_frozen_druids")
    struct Druid { mixin Helper!(starlight, 62_793); }

    @creature("npc_wrath_hodir_frozen_shamans")
    struct Shaman { mixin Helper!(stormCloud, 61_924); }

    @creature("npc_wrath_hodir_frozen_healers")
    struct Healer { mixin Helper!(greatHeal, 61_923); }

    @creature("npc_wrath_icicle")
    struct Icicle
    {
        enum Step : ubyte { impact }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            steps.after(Step.impact, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(me.self.entry == packedIcicle ? packedIceShards : iceShards, triggered: true);
        }
    }
}
