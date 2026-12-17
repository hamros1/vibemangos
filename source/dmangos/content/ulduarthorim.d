/// Thorim's arena, the two gauntlet gates, and Sif's hard-mode intervention.
module dmangos.content.ulduarthorim;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.ulduarfeats : UlduarFeat;
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarkologarn : kologarnState;

    package enum uint thorimEntry = 32_865, colossusEntry = 32_872, giantEntry = 32_873;
    package enum Tag thorimState = tag!"ulduar.thorim", corridorState = tag!"ulduar.thorim_corridor";
    package enum Tag thorimHard = tag!"ulduar.thorim_hard", thorimLever = tag!"ulduar.thorim_open_lever";
    package enum Tag thorimFaction = tag!"ulduar.thorim_horde";
    private enum Tag openingKilled = tag!"ulduar.thorim_opening_death", helpSif = tag!"ulduar.thorim_sif_assist";
    private enum uint sifEntry = 33_196, behemoth = 32_882, acolyte = 32_886;
    private enum uint sheath = 62_276, hammer = 62_042, deafening = 62_470, dominion = 62_507, weakened = 62_565;
    private enum uint strike = 62_130, charge = 62_279, overload = 62_392, blast = 64_972;
    private enum uint[2] lightning = [62_131, 64_390];
    private enum uint thunderOrb = 33_378, pillarOfLightning = 62_976, lightningRelease = 62_466;
    private enum uint[2] berserk = [62_560, 62_555]; // on the balcony, all his allies too; in the arena
    private enum uint ringGuard = 32_874, honorGuard = 32_875, corridorAcolyte = 33_110;
    private immutable Location arena = Location(2134.9f, -263.7f, 419.84f, 1.57f);
    private immutable Location balcony = Location(2148.3f, -297.8f, 438.33f, 2.69f);
    private immutable Location[6] opening = [
        Location(2139.6f, -262.2f, 419.84f, 5.83f), Location(2129.3f, -261.7f, 419.84f, 4.93f),
        Location(2133.9f, -255.6f, 419.84f, 5.09f), Location(2142.4f, -257.1f, 419.84f, 5.31f),
        Location(2130.2f, -269.1f, 419.84f, 0.21f), Location(2135.9f, -271.3f, 419.84f, 1.21f),
    ];
    private immutable Location[4] entries = [
        Location(2154.2f, -276.0f, 419.84f, 2.82f), Location(2116.1f, -278.3f, 419.84f, 0.32f),
        Location(2155.0f, -247.1f, 419.84f, 3.52f), Location(2115.0f, -245.9f, 419.84f, 5.58f),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(thorimEntry, kill: [34_239, 34_240]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(hammer, explicitTargetEffects: 0b111),
        SpellRule(deafening, pulsesOnCreature: true),
        SpellRule(pillarOfLightning, pulsesOnCreature: true, explicitTargetEffects: 1),
    ];

    @creature("boss_wrath_thorim")
    struct Thorim
    {
        enum Phase : ubyte { idle, opening, gauntlet, arena, finished }
        enum Step : ubyte { watch, wave, hammer, pillar, sifChannel, hardExpired, jump, strike, chain, charge,
            release, berserk, victory, leave, remember, sifSpeaks, outroFirst, outroSecond, outroThird }
        Schedule!Step steps;
        Phase phase;
        EntityRef sif, challenger, chargedOrb;
        EntityRef[] starters, waves;
        ubyte mode;
        bool hard;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
            beginWaiting(me);
        }

        private void beginWaiting(ref CreatureContext me)
        {
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.combatMovement(on: false);
            me.melee(on: false);
            steps.every(Step.watch, 500.msecs);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            if (e.id != openingKilled || phase != Phase.opening || !starters.canFind(e.from))
                return;
            foreach (ref fighter; starters)
                if (fighter == e.from)
                    fighter = EntityRef.init;
            if (!starters.canFind!(fighter => !!fighter))
                prepareGauntlet(me);
        }

        private void prepareGauntlet(ref CreatureContext me)
        {
            phase = Phase.gauntlet;
            hard = true;
            if (const player = arenaTarget(me))
                me.attack(player);
            me.holdCombat(on: true);
            me.signalDungeon(thorimState, EncounterState.inProgress);
            me.castSelf(sheath, triggered: true);
            me.sayText(33_145); // "Interlopers! You mortals who dare to interfere with my sport will pay.... Wait--you...."
            steps.after(Step.remember, 9.seconds);
            steps.after(Step.sifSpeaks, 16_500.msecs);
            sif = me.summon(sifEntry, balcony);
            steps.every(Step.wave, 12.seconds, 12.seconds);
            steps.every(Step.hammer, 25.seconds, 16.seconds);
            steps.every(Step.pillar, 20.seconds, 20.seconds);
            steps.after(Step.sifChannel, 22.seconds);
            steps.after(Step.hardExpired, 180.seconds);
            steps.after(Step.berserk, 365.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.attacker.isPlayer)
                return;
            if (phase == Phase.gauntlet && me.askDungeon(corridorState) == 2)
            {
                Location at;
                if (me.locationOf(e.attacker, at) && at.z > 435 && at.distanceSq(me.location) <= 35 * 35)
                {
                    challenger = e.attacker;
                    steps.after(Step.jump, 1.msecs);
                }
            }
            else if (phase == Phase.arena && e.after == 0)
            {
                phase = Phase.finished;
                steps.clear();
                steps.after(Step.victory, 1.msecs);
            }
        }

        private void jumpIntoArena(ref CreatureContext me)
        {
            phase = Phase.arena;
            foreach (step; [Step.wave, Step.hammer, Step.pillar, Step.sifChannel, Step.hardExpired])
                steps.cancel(step);
            me.sayText(33_148); // "Impertinent whelps, you dare challenge me atop my pedestal? ..."
            me.removeAura(me.self, sheath);
            me.teleport(arena);
            me.resetThreat();
            me.melee(on: true);
            me.combatMovement(on: true);
            me.zoneCombat();
            const player = arenaTarget(me);
            me.attack(player ? player : challenger);
            if (hard && sif)
            {
                me.signal(sif, helpSif);
                me.signalDungeon(featMark, UlduarFeat.siffed);
            }
            steps.every(Step.strike, 15.seconds, 20.seconds);
            steps.every(Step.chain, 10.seconds, 8.seconds);
            steps.every(Step.charge, 8.seconds, 16.seconds);
        }

        /// One of the orbs above the arena charges, its pillar of lightning to be seen for eight seconds: where the
        /// lightning Thorim then draws from it will pass.
        private void chargeOrb(ref CreatureContext me)
        {
            enum float above = 428; // the orbs up on the pillars; each has one at its foot

            EntityRef[16] orbs;
            EntityRef[16] upper, lower;
            size_t high, low;
            foreach (orb; orbs[0 .. me.creaturesNearby(thunderOrb, 90, orbs[])])
            {
                Location at;
                if (!me.locationOf(orb, at))
                    continue;
                if (at.z > above)
                    upper[high++] = orb;
                else
                    lower[low++] = orb;
            }
            if (!high)
                return;
            chargedOrb = upper[me.random(cast(uint) high)];
            Location top;
            EntityRef foot;
            float nearest = float.max;
            if (me.locationOf(chargedOrb, top))
                foreach (orb; lower[0 .. low])
                {
                    Location at;
                    if (me.locationOf(orb, at) && at.distanceSq2d(top) < nearest)
                    {
                        nearest = at.distanceSq2d(top);
                        foot = orb;
                    }
                }
            if (foot)
                me.castAs(chargedOrb, pillarOfLightning, foot, triggered: true);
            steps.after(Step.release, 8.seconds);
        }

        private void releaseLightning(ref CreatureContext me)
        {
            if (!me.alive(chargedOrb))
                return;
            me.interrupt();
            me.face(chargedOrb);
            me.castSpell(lightningRelease, chargedOrb, triggered: true);
            me.castSelf(charge, triggered: true);
        }

        private void watchRaid(ref CreatureContext me)
        {
            if (phase == Phase.finished)
                return;
            const player = arenaTarget(me);
            if (phase == Phase.idle)
            {
                if (player && me.askDungeon(kologarnState) == EncounterState.done)
                    openArena(me);
                return;
            }
            if (phase == Phase.gauntlet && me.askDungeon(corridorState) == 2)
                me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            if (!player && (phase != Phase.arena || !me.alive(challenger)))
                me.evade();
        }

        private void openArena(ref CreatureContext me)
        {
            phase = Phase.opening;
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            const horde = me.askDungeon(thorimFaction) != 0;
            const soldier = horde ? 32_885 : 32_883;
            const captain = horde ? 32_908 : 32_907;
            const uint[] roster = [behemoth, captain, soldier, soldier, acolyte, acolyte];
            foreach (i; 0 .. (mode ? roster.length : 5))
                if (const fighter = me.summon(roster[i], opening[i]))
                    starters ~= fighter;
        }

        private EntityRef arenaTarget(ref CreatureContext me)
        {
            EntityRef[25] nearby, inside;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(125, nearby[])])
            {
                Location at;
                if (me.locationOf(player, at) && at.distanceSq2d(arena) <= 37 * 37 && at.z >= 414 && at.z < 426)
                    inside[count++] = player;
            }
            return count ? inside[me.random(cast(uint)count)] : EntityRef.init;
        }

        private void addWave(ref CreatureContext me)
        {
            const player = arenaTarget(me);
            if (!player)
                return;
            const uint[] roster = [32_904, 32_904, 32_876, 32_877, 32_878];
            foreach (i; 0 .. (mode ? 5 : 3))
                if (const add = me.summon(roster[me.random(cast(uint)roster.length)], entries[me.random(4)]))
                {
                    waves ~= add;
                    me.attack(add, player);
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.watch: watchRaid(me); break;
            case Step.wave: addWave(me); break;
            case Step.hammer:
                if (const player = arenaTarget(me))
                    me.castSpell(hammer, player, triggered: true);
                break;
            case Step.pillar:
                if (const player = arenaTarget(me))
                    me.castAs(player, blast, player, triggered: true);
                break;
            case Step.sifChannel:
                if (me.alive(sif))
                    me.castAs(sif, dominion, me.self);
                break;
            case Step.hardExpired:
                hard = false;
                me.sayAs(sif, 33_368); // "These pathetic mortals are harmless, beneath my station. Dispose of them!"
                me.despawn(sif, 5000);
                me.castSelf(weakened, triggered: true);
                break;
            case Step.jump: jumpIntoArena(me); break;
            case Step.strike: me.castSpell(strike); break;
            case Step.chain:
                if (const player = arenaTarget(me))
                    me.castSpell(lightning[mode], player);
                break;
            case Step.charge: chargeOrb(me); break;
            case Step.release: releaseLightning(me); break;
            case Step.berserk:
                // "My patience has reached its limit!" or "Failures! Weaklings!"
                me.sayText(phase == Phase.arena ? 33_365 : 33_274);
                me.castSelf(berserk[phase == Phase.arena], triggered: true);
                if (phase == Phase.gauntlet)
                    me.castSelf(overload, triggered: true);
                break;
            case Step.victory:
                me.sayText(33_948); // "Stay your arms! I yield!"
                steps.after(Step.outroFirst, 4.seconds);
                steps.after(Step.outroSecond, hard ? 8.seconds : 11.seconds);
                steps.after(Step.outroThird, hard ? 19.seconds : 21.seconds);
                me.signalDungeon(thorimHard, hard ? 1 : 0);
                me.signalDungeon(thorimState, EncounterState.done);
                clearWave(me);
                me.holdCombat(on: false);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                me.evade();
                steps.after(Step.leave, 34.seconds);
                break;
            case Step.leave: me.despawn(); break;
            case Step.remember: me.sayText(33_270); break; // "I remember you... in the mountains...."
            case Step.sifSpeaks: me.sayAs(sif, 33_325); break; // "Thorim, my lord! Why else would these invaders ..."
            // "I feel as though I am awakening from a nightmare ...", "Sif... was Sif here? ...", "I need time to
            // reflect...."; after Sif fought at his side "You! Fiend, you are not my beloved! Be gone!" and so on.
            case Step.outroFirst: me.sayText(hard ? 33_952 : 33_949); break;
            case Step.outroSecond: me.sayText(hard ? 33_953 : 33_950); break;
            case Step.outroThird: me.sayText(hard ? 33_954 : 33_951); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (phase == Phase.finished)
                return;
            steps.clear();
            phase = Phase.idle;
            clearWave(me);
            me.removeAura(me.self, sheath);
            me.removeAura(me.self, weakened);
            me.removeAura(me.self, charge);
            me.holdCombat(on: false);
            me.signalDungeon(thorimState, EncounterState.notStarted);
            beginWaiting(me);
        }

        private void clearWave(ref CreatureContext me)
        {
            foreach (fighter; starters)
                if (fighter)
                    me.despawn(fighter);
            foreach (fighter; waves)
                me.despawn(fighter);
            if (sif)
                me.despawn(sif);
            sif = EntityRef.init;
            starters = waves = null;
        }
    }

    /// Whom a soldier of the arena or the corridor casts at.
    private enum Whom : ubyte { victim, self, ally }

    private struct SoldierSkill
    {
        uint spell;
        Whom whom;
        ubyte first, every; /// seconds
    }

    private struct SoldierKit
    {
        uint entry;
        const(SoldierSkill)[] skills;
    }

    private immutable SoldierKit[] soldierKits = [
        SoldierKit(behemoth, [SoldierSkill(62_315, Whom.victim, 4, 14), SoldierSkill(62_316, Whom.victim, 9, 12)]),
        SoldierKit(32_907, [SoldierSkill(62_317, Whom.victim, 3, 6), SoldierSkill(62_444, Whom.victim, 7, 9),
            SoldierSkill(64_978, Whom.victim, 5, 11)]),
        SoldierKit(32_908, [SoldierSkill(62_317, Whom.victim, 3, 6), SoldierSkill(62_444, Whom.victim, 7, 9),
            SoldierSkill(64_978, Whom.victim, 5, 11)]),
        SoldierKit(32_883, [SoldierSkill(62_318, Whom.victim, 5, 13), SoldierSkill(16_496, Whom.victim, 2, 3)]),
        SoldierKit(32_885, [SoldierSkill(62_318, Whom.victim, 5, 13), SoldierSkill(16_496, Whom.victim, 2, 3)]),
        SoldierKit(acolyte, [SoldierSkill(62_333, Whom.ally, 4, 9), SoldierSkill(62_334, Whom.ally, 8, 12)]),
        // the arena's waves
        SoldierKit(32_876, [SoldierSkill(35_054, Whom.victim, 4, 9), SoldierSkill(33_500, Whom.self, 8, 14)]),
        SoldierKit(32_877, [SoldierSkill(62_322, Whom.victim, 3, 7), SoldierSkill(62_320, Whom.self, 1, 250)]),
        SoldierKit(32_878, [SoldierSkill(62_327, Whom.victim, 3, 5), SoldierSkill(62_321, Whom.self, 6, 35),
            SoldierSkill(62_328, Whom.ally, 9, 12)]),
        SoldierKit(32_904, [SoldierSkill(62_326, Whom.victim, 3, 10), SoldierSkill(38_313, Whom.victim, 6, 9)]),
        // the corridor's guards
        SoldierKit(ringGuard, [SoldierSkill(64_151, Whom.victim, 4, 10), SoldierSkill(62_331, Whom.victim, 8, 14)]),
        SoldierKit(honorGuard, [SoldierSkill(42_724, Whom.victim, 3, 8), SoldierSkill(62_332, Whom.victim, 7, 14),
            SoldierSkill(48_639, Whom.victim, 5, 12)]),
        SoldierKit(corridorAcolyte, [SoldierSkill(62_333, Whom.ally, 4, 9), SoldierSkill(62_334, Whom.ally, 8, 12)]),
    ];

    /// The skills of one of Thorim's soldiers, as its entry's kit has them.
    private mixin template Soldiering(Tag atDeath = Tag.init)
    {
        enum Cast : ubyte { first, second, third }
        Schedule!Cast casts;

        private const(SoldierKit)* kit(ref CreatureContext me)
        {
            foreach (ref one; soldierKits)
                if (one.entry == me.self.entry)
                    return &one;
            return null;
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (const own = kit(me))
                foreach (i, skill; own.skills)
                    if (skill.spell)
                        casts.every(cast(Cast) i, skill.first.seconds, skill.every.seconds);
        }

        void on(ref CreatureContext me, Cast step)
        {
            const own = kit(me);
            if (own is null || me.casting)
                return;
            const skill = own.skills[step];
            final switch (skill.whom)
            {
            case Whom.victim: me.castSpell(skill.spell); break;
            case Whom.self: me.castSelf(skill.spell); break;
            case Whom.ally: me.castSpell(skill.spell, mostWounded(me)); break;
            }
        }

        private EntityRef mostWounded(ref CreatureContext me)
        {
            EntityRef chosen = me.self;
            uint least = me.healthPercent;
            EntityRef[12] near;
            foreach (ref one; soldierKits)
                foreach (friend; near[0 .. me.creaturesNearby(one.entry, 35, near[])])
                    if (me.alive(friend) && me.healthPercentOf(friend) < least)
                    {
                        least = me.healthPercentOf(friend);
                        chosen = friend;
                    }
            return chosen;
        }

        void on(ref CreatureContext me, const ref Reset e) { casts.clear(); }

        static if (atDeath != Tag.init)
            void on(ref CreatureContext me, const ref Died e)
            {
                if (const boss = me.creatureNearby(thorimEntry, 110))
                    me.signal(boss, atDeath);
            }
    }

    @creature("npc_wrath_thorim_opening_combatant")
    struct OpeningCombatant { mixin Soldiering!openingKilled; }

    @creature("npc_wrath_thorim_arena_combatant")
    struct ArenaCombatant { mixin Soldiering!(); }

    private struct Post { uint entry; Location at; }

    /// The guards that stand with the Runic Colossus, and with the Ancient Rune Giant.
    private immutable Post[] colossusGuards = [
        Post(ringGuard, Location(2218.38f, -297.50f, 412.18f, 1.03f)),
        Post(ringGuard, Location(2235.07f, -297.98f, 412.18f, 1.61f)),
        Post(ringGuard, Location(2235.26f, -338.34f, 412.18f, 1.59f)),
        Post(ringGuard, Location(2217.69f, -337.39f, 412.18f, 1.24f)),
        Post(corridorAcolyte, Location(2227.58f, -308.30f, 412.18f, 1.59f)),
        Post(corridorAcolyte, Location(2227.47f, -345.37f, 412.18f, 1.57f)),
    ];
    private immutable Post[] giantGuards = [
        Post(honorGuard, Location(2198.05f, -428.77f, 419.95f, 6.06f)),
        Post(honorGuard, Location(2220.31f, -436.22f, 412.26f, 1.06f)),
        Post(honorGuard, Location(2158.88f, -441.73f, 438.25f, 0.13f)),
        Post(corridorAcolyte, Location(2198.29f, -436.92f, 419.95f, 0.26f)),
        Post(corridorAcolyte, Location(2230.93f, -434.27f, 412.26f, 1.93f)),
    ];

    private mixin template CorridorGuard(alias posts)
    {
        EntityRef[] company;

        private void muster(ref CreatureContext me)
        {
            foreach (guard; company)
                if (me.alive(guard))
                    me.despawn(guard);
            company = null;
            foreach (post; posts)
                if (const guard = me.summon(post.entry, post.at))
                    company ~= guard;
        }
    }

    /// The Runic Colossus: he smashes one side of the hall, then the other, until somebody reaches him.
    @creature("npc_wrath_runic_colossus")
    struct Colossus
    {
        enum Step : ubyte { hall, blast, barrier, smash, rush }
        enum uint barrier = 62_338, smash = 62_339, rush = 62_613, hallBlast = 62_465;
        enum uint[2] armRaised = [62_057, 62_058]; // right, left: five seconds' warning
        enum uint[2] hallSide = [33_140, 33_141];
        Schedule!Step steps;
        ubyte side;
        float reached = 0; // how far down the hall the blasts have come

        mixin CorridorGuard!colossusGuards;

        void on(ref CreatureContext me, const ref Spawned e) { standGuard(me); }
        void on(ref CreatureContext me, const ref Reset e) { standGuard(me); }
        void on(ref CreatureContext me, const ref Died e)
        {
            if (const boss = me.creatureNearby(thorimEntry, 200))
                me.sayAs(boss, 34_241); // "Do not hold back! Destroy them!"
        }

        private void standGuard(ref CreatureContext me)
        {
            steps.clear();
            muster(me);
            steps.every(Step.hall, 3.seconds, 9.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.clear();
            me.interrupt();
            me.zoneCombat();
            steps.every(Step.barrier, 13.seconds, 40.seconds);
            steps.every(Step.smash, 16.seconds, 17.seconds);
            steps.every(Step.rush, 21.seconds, 20.seconds);
        }

        private bool hallEntered(ref CreatureContext me)
        {
            if (me.askDungeon(thorimState) != EncounterState.inProgress)
                return false;
            EntityRef[25] near;
            foreach (player; near[0 .. me.playersNear(150, near[])])
            {
                Location at;
                if (me.locationOf(player, at) && at.x > 2195 && at.y < -255 && at.z < 425)
                    return true;
            }
            return false;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.hall:
                if (!hallEntered(me))
                    break;
                side ^= 1;
                reached = 0;
                me.castSelf(armRaised[side]);
                steps.every(Step.blast, 5.seconds, 400.msecs);
                break;
            case Step.blast: blastOn(me); break;
            case Step.barrier:
                me.sayText(33_267); // "%s surrounds itself with a crackling Runic Barrier!"
                me.castSelf(barrier);
                break;
            case Step.smash: me.castSpell(smash); break;
            case Step.rush:
                if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notInMelee))
                    me.castSpell(rush, player);
                break;
            }
        }

        /// The blasts run down the side he struck, away from him.
        private void blastOn(ref CreatureContext me)
        {
            enum float stride = 13, hallLength = 145;

            EntityRef[16] row;
            foreach (bunny; row[0 .. me.creaturesNearby(hallSide[side], hallLength, row[])])
            {
                const away = me.distanceTo(bunny);
                if (away > reached && away <= reached + stride)
                    me.castAs(bunny, hallBlast, bunny, triggered: true);
            }
            reached += stride;
            if (reached >= hallLength)
                steps.cancel(Step.blast);
        }
    }

    @creature("npc_wrath_ancient_rune_giant")
    struct Giant
    {
        enum Step : ubyte { stomp, detonation }
        enum uint fortification = 62_942, stomp = 62_411, detonation = 62_526;
        Schedule!Step steps;

        mixin CorridorGuard!giantGuards;

        void on(ref CreatureContext me, const ref Spawned e) { muster(me); }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            muster(me);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.sayText(33_523); // "%s fortifies nearby allies with runic might!"
            me.castSelf(fortification, triggered: true);
            steps.every(Step.stomp, 10.seconds, 11.seconds);
            steps.every(Step.detonation, 25.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.stomp)
                me.castSelf(stomp);
            else if (const player = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(detonation, player);
        }
    }

    @creature("boss_wrath_sif")
    struct Sif
    {
        enum Cast : ubyte { bolt, volley, nova, storm }
        Schedule!Cast casts;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != helpSif || e.from.entry != thorimEntry)
                return;
            me.sayText(33_369); // "Impossible! Lord Thorim, I will bring your foes a frigid death!"
            Location at = arena;
            at.x += 8;
            me.teleport(at);
            casts.every(Cast.bolt, 2.seconds, 3.seconds);
            casts.every(Cast.volley, 12.seconds, 13.seconds);
            casts.every(Cast.nova, 17.seconds, 19.seconds);
            casts.every(Cast.storm, 8.seconds, 24.seconds);
        }

        void on(ref CreatureContext me, Cast step)
        {
            const mode = me.askDungeon(raidMode) & 1;
            final switch (step)
            {
            case Cast.bolt:
                EntityRef[25] nearby;
                const count = me.playersNear(40, nearby[]);
                if (count && !me.casting)
                    me.castSpell(mode ? 62_601 : 62_583, nearby[me.random(cast(uint)count)]);
                break;
            case Cast.volley:
                me.interrupt();
                me.castSelf(mode ? 62_604 : 62_580);
                break;
            case Cast.nova: // "Teleport near a random enemy", then the nova there
                me.interrupt();
                EntityRef[25] foes;
                const foesNear = me.playersNear(60, foes[]);
                Location beside;
                if (foesNear && me.locationOf(foes[me.random(cast(uint) foesNear)], beside))
                    me.teleport(beside);
                me.castSelf(mode ? 62_605 : 62_597);
                break;
            case Cast.storm: me.castSelf(mode ? 62_602 : 62_576, triggered: true); break;
            }
        }
    }

    @gameObject("go_wrath_thorim_lever")
    struct Lever
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            if (go.askDungeon(thorimState) == EncounterState.inProgress)
                go.signalDungeon(thorimLever);
        }
    }
}
