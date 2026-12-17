/// The Lich King at the Frozen Throne. Encounter and transition timers live on the raid's boss.
module dmangos.content.icecrownlichking;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : retry;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import core.time : Duration;
    import dmangos.content.icecrown : raidMode;
    import dmangos.content.icecrownthroneadds : assigned, carried;
    import dmangos.content.icecrownfrostmourne : Frostmourne, harvestTarget;

    package enum Tag throneOpen = tag!"icecrown.throne_open", lichKingState = tag!"icecrown.lich_king",
        throneIntro = tag!"icecrown.throne_intro", throneRim = tag!"icecrown.throne_rim";
    package enum Tag throneRimWarning = tag!"icecrown.throne_rim_warning",
        thronePlatform = tag!"icecrown.throne_platform", throneResurrect = tag!"icecrown.throne_resurrection";
    package enum uint lichKing = 36_597, tirion = 38_995;
    package enum uint corpseTerenas = 38_579;
    private enum uint shambler = 37_698, ghoul = 37_695, sphere = 36_633, ragingSpirit = 36_701;
    private enum uint valkyr = 36_609, vileSpirit = 37_799, defile = 38_757, shadowTrap = 39_137;
    private enum uint infest = 70_541, plague = 70_337;
    private enum uint[4] winter = [68_981, 74_270, 74_271, 74_272], winterAgain = [72_259, 74_273, 74_274, 74_275];
    private enum uint pain = 72_133, quake = 72_262, reaper = 69_409, harvest = 68_980, harvestAll = 73_654;
    private enum uint berserk = 26_662, fury = 72_350, massResurrection = 72_429;
    private enum uint[4] infestVersions = [infest, 73_779, 73_780, 73_781];
    private enum uint[4] plagueVersions = [plague, 73_912, 73_913, 73_914];
    private enum uint[4] plagueJumps = [70_338, 73_785, 73_786, 73_787];
    private enum uint plagueSiphon = 74_074;
    private enum uint[4] reaperVersions = [reaper, 73_797, 73_798, 73_799];
    private enum uint raiseDead = 71_769, iceLock = 71_614, brokenFrostmourne = 72_398, shatterIce = 69_299, disarm = 72_405;
    package immutable Location platform = Location(503.62f, -2124.66f, 840.94f, 3.141593f);
    package immutable Location tirionAt = Location(481.85f, -2117.23f, 840.94f, 3.141593f);

    immutable SpellRule[] spellRules = [
        SpellRule(winter[0], pulsesOnCreature: true), SpellRule(winter[1], pulsesOnCreature: true),
        SpellRule(winter[2], pulsesOnCreature: true), SpellRule(winter[3], pulsesOnCreature: true),
        SpellRule(winterAgain[0], pulsesOnCreature: true), SpellRule(winterAgain[1], pulsesOnCreature: true),
        SpellRule(winterAgain[2], pulsesOnCreature: true), SpellRule(winterAgain[3], pulsesOnCreature: true),
        SpellRule(fury, effectRadius: [100, 100, 0]),
        SpellRule(plagueJumps[0], explicitTargetEffects: 1, notifiesOnCreatureDeath: true),
        SpellRule(plagueJumps[1], explicitTargetEffects: 1, notifiesOnCreatureDeath: true),
        SpellRule(plagueJumps[2], explicitTargetEffects: 1, notifiesOnCreatureDeath: true),
        SpellRule(plagueJumps[3], explicitTargetEffects: 1, notifiesOnCreatureDeath: true),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(lichKing, kill: [38_038, 38_040]),
    ];

    @creature("boss_wrath_frozen_throne_scene_tirion")
    struct Tirion
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (me.askDungeon(throneOpen) && me.askDungeon(lichKingState) == EncounterState.notStarted)
            {
                GossipMenu menu;
                menu.add(GossipIcon.chat, "We're ready, Highlord.", throneIntro);
                me.sendGossip(e.player, 15_290, menu, withQuests: false);
            }
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == throneIntro && me.askDungeon(throneOpen)
                && me.askDungeon(lichKingState) == EncounterState.notStarted)
                me.signalDungeon(throneIntro, cast(int) e.player.guid);
        }
    }

    /// What he and Tirion say before the fight.
    private static immutable Beat[] challenge = [
        { at: 0, text: 38_070 },
        { at: 5000, call: "comeForward" },
        { at: 14_000, text: 38_109, by: tirion },
        { at: 23_000, text: 38_071 },
        { at: 48_000, text: 38_110, by: tirion },
        { at: 54_000, text: 38_072 },
        { at: 55_000, call: "beginFight" },
    ];

    /// His end, at a tenth of his health: the raid falls, Tirion breaks free and Frostmourne, and Terenas raises the
    /// fallen.
    private static immutable Beat[] lastWords = [
        { at: 1000, call: "giveFury" },
        { at: 3600, text: 38_074 },
        { at: 35_600, text: 38_075 },
        { at: 44_600, text: 38_076 },
        { at: 70_600, call: "takeTheCentre" },
        { at: 73_600, text: 38_077 },
        { at: 74_600, spell: raiseDead },
        { at: 102_600, text: 38_078 },
        { at: 109_600, text: 38_111, by: tirion },
        { at: 125_600, call: "freeTirion" },
        { at: 129_600, call: "breakFrostmourne" },
        { at: 132_100, text: 38_080 },
        { at: 137_100, text: 38_112, by: tirion },
        { at: 143_100, call: "summonTerenas" },
        { at: 145_100, text: 38_117, by: corpseTerenas },
        { at: 157_100, call: "raiseTheFallen" },
        { at: 159_100, call: "mayDie" },
        { at: 164_100, text: 39_003 },
        { at: 174_100, text: 39_004 },
    ];

    @creature("boss_wrath_icecrown_lich_king")
    struct TheLichKing
    {
        enum Phase : ubyte { idle, intro, first, firstWinter, second, secondWinter, third, finale }
        enum Step : ubyte
        {
            infest, plague, ghouls, horror, trap, pain, spheres, spirit, quakeWarning, quake, valkyrs, reaper,
            defile, vile, harvest, harvestTick, berserk,
        }
        Schedule!Step steps;
        Sequence!(challenge, "challenge") beforeFight;
        Sequence!(lastWords, "last_words") ending;
        Phase phase;
        EntityRef starter;
        Frostmourne inside;
        ubyte mode;
        Location seat; /// his throne

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.deathPrevention(on: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == harvestTarget && phase == Phase.third && e.from.isPlayer)
            {
                const first = !inside.occupied;
                if (inside.admit(me, e.from, (mode & 2) != 0))
                {
                    me.holdCombat(on: true);
                    if (first && (mode & 2)) // the whole raid is inside: nothing falls on the platform meanwhile
                    {
                        steps.after(Step.defile, 50.seconds);
                        steps.after(Step.vile, 50.seconds);
                    }
                    if (mode & 2)
                    {
                        me.combatMovement(on: false);
                        me.melee(on: false);
                    }
                    steps.after(Step.harvestTick, 1.seconds);
                }
                return;
            }
            if (e.id != throneIntro || phase != Phase.idle || !me.askDungeon(throneOpen))
                return;
            starter = EntityRef(cast(uint) e.value);
            mode = cast(ubyte) me.askDungeon(raidMode);
            phase = Phase.intro;
            seat = me.location;
            me.signalDungeon(lichKingState, EncounterState.special);
            beforeFight.start();
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (phase == Phase.third && !e.gone)
                inside.wardenDied(e.summoned);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (phase != Phase.first)
                return;
            me.sayText(38_073);
            me.signalDungeon(lichKingState, EncounterState.inProgress);
            me.zoneCombat();
            steps.after(Step.infest, 15.seconds);
            steps.after(Step.plague, 30.seconds);
            steps.after(Step.ghouls, 10.seconds);
            steps.after(Step.horror, 20.seconds);
            steps.after(Step.berserk, 900.seconds);
            if (mode & 2)
                steps.after(Step.trap, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (phase == Phase.first && e.after <= 70)
                transition(me, Phase.firstWinter);
            else if (phase == Phase.second && e.after <= 40)
                transition(me, Phase.secondWinter);
            else if (phase == Phase.third && e.after <= 10)
                startFinale(me);
        }

        private void transition(ref CreatureContext me, Phase next)
        {
            phase = next;
            cancelAttackSteps();
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.moveNow(platform, 1);
            me.signalDungeon(throneRim, 1);
            me.sayText(38_046);
            me.castSelf(phase == Phase.firstWinter ? winter[mode] : winterAgain[mode], triggered: true);
            steps.after(Step.pain, 3.seconds);
            steps.after(Step.spheres, 6.seconds);
            steps.after(Step.spirit, 12.seconds);
            steps.after(Step.quakeWarning, 54.seconds);
            steps.after(Step.quake, 60.seconds);
        }

        private void cancelAttackSteps()
        {
            foreach (step; [Step.infest, Step.plague, Step.ghouls, Step.horror, Step.trap, Step.pain, Step.spheres,
                Step.spirit, Step.valkyrs, Step.reaper, Step.defile, Step.vile, Step.harvest])
                steps.cancel(step);
        }

        private void quakePlatform(ref CreatureContext me)
        {
            cancelAttackSteps();
            me.sayText(38_047);
            me.castSelf(quake, triggered: true);
            me.removeAura(me.self, winter[mode]);
            me.removeAura(me.self, winterAgain[mode]);
            me.signalDungeon(throneRim, 0);
            me.combatMovement(on: true);
            me.melee(on: true);
            if (phase == Phase.firstWinter)
            {
                phase = Phase.second;
                steps.after(Step.valkyrs, 10.seconds);
                steps.after(Step.infest, 6.seconds);
            }
            else
            {
                phase = Phase.third;
                steps.after(Step.vile, 15.seconds);
                steps.after(Step.harvest, 25.seconds);
            }
            steps.after(Step.reaper, 18.seconds);
            steps.after(Step.defile, 20.seconds);
        }

        private void startFinale(ref CreatureContext me)
        {
            phase = Phase.finale;
            steps.clear();
            me.deathPrevention(on: true);
            me.holdCombat(on: true);
            inside.restoreEveryone(me);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.interrupt();
            ending.start();
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step <= Step.harvest && me.casting)
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.infest: castRepeat(me, step, infest, me.self, 21.seconds); break;
            case Step.plague:
                const sick = otherPlayer(me);
                castRepeat(me, step, plague, sick, 30.seconds);
                if (me.hasAura(sick, plagueVersions[mode]))
                    me.sayText(39_695, sick);
                break;
            case Step.ghouls:
                spawnRaidAdds(me, ghoul, 3, 5);
                steps.after(step, 30.seconds);
                break;
            case Step.horror:
                spawnRaidAdds(me, shambler, 1, 8);
                steps.after(step, 60.seconds);
                break;
            case Step.trap:
                summonOn(me, shadowTrap, otherPlayer(me), 45_000);
                steps.after(step, 16.seconds);
                break;
            case Step.pain: castRepeat(me, step, pain, otherPlayer(me), 3.seconds); break;
            case Step.spheres:
                spawnRaidAdds(me, sphere, 1, 23);
                steps.after(step, 6.seconds);
                break;
            case Step.spirit:
                const original = otherPlayer(me);
                if (const reflection = summonOn(me, ragingSpirit, original, 0))
                    me.signal(reflection, assigned, cast(int) original.guid);
                steps.after(step, phase == Phase.secondWinter ? 13.seconds : 20.seconds);
                break;
            case Step.quakeWarning: me.signalDungeon(throneRimWarning, 1); break;
            case Step.quake: quakePlatform(me); break;
            case Step.valkyrs:
                me.sayText(38_052);
                callValKyr(me);
                steps.after(step, 45.seconds);
                break;
            case Step.reaper: castRepeat(me, step, reaper, me.victim, 30.seconds); break;
            case Step.defile:
                me.sayText(39_688);
                summonOn(me, defile, otherPlayer(me), 35_000);
                steps.after(step, 32.seconds);
                break;
            case Step.vile:
                spawnRaidAdds(me, vileSpirit, 10, 12);
                steps.after(step, 30.seconds);
                break;
            case Step.harvest:
                me.sayText(38_042);
                castRepeat(me, step, mode & 2 ? harvestAll : harvest, mode & 2 ? me.self : otherPlayer(me), 70.seconds);
                break;
            case Step.harvestTick:
                if (inside.update(me))
                    steps.after(step, 1.seconds);
                else
                {
                    me.holdCombat(on: false);
                    me.combatMovement(on: true);
                    me.melee(on: true);
                }
                break;
            case Step.berserk:
                me.sayText(38_041);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        void comeForward(ref CreatureContext me) { me.moveNow(platform, 2); }

        void beginFight(ref CreatureContext me)
        {
            if (!me.alive(starter))
            {
                EntityRef[1] other;
                if (!me.playersNear(150, other[]))
                {
                    resetFight(me); // (he has not fought yet: no evade, no `Reset`)
                    me.moveNow(seat, 3);
                    return;
                }
                starter = other[0];
            }
            phase = Phase.first;
            me.castSelf(iceLock, triggered: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.reactState(Reaction.defensive);
            me.attack(starter);
        }

        void takeTheCentre(ref CreatureContext me) { me.moveNow(platform, 4); }

        void freeTirion(ref CreatureContext me)
        {
            if (auto ally = me.creatureNearby(tirion, 120))
            {
                me.removeAura(ally, iceLock);
                me.castAs(ally, shatterIce, ally, triggered: true);
            }
        }

        void breakFrostmourne(ref CreatureContext me)
        {
            me.removeAura(me.self, raiseDead);
            me.castSelf(brokenFrostmourne, triggered: true);
            me.castSelf(disarm, triggered: true);
            me.signalDungeon(thronePlatform, 1);
        }

        void summonTerenas(ref CreatureContext me) { me.summon(corpseTerenas, tirionAt, 30_000); }

        void raiseTheFallen(ref CreatureContext me)
        {
            auto king = me.creatureNearby(corpseTerenas, 120);
            if (!king)
                king = me.summon(corpseTerenas, tirionAt, 30_000);
            me.sayAs(king, 38_118);
            me.castAs(king, massResurrection, king, triggered: true);
            me.signalDungeon(throneResurrect);
        }

        void mayDie(ref CreatureContext me) { me.deathPrevention(on: false); }

        void giveFury(ref CreatureContext me)
        {
            clearAdds(me);
            me.castSelf(fury, triggered: true);
        }

        private void castRepeat(ref CreatureContext me, Step step, uint spell, EntityRef who, Duration period)
        {
            steps.after(step, who && me.castSpell(spell, who) == ActionResult.ok ? period : retry);
        }

        private EntityRef otherPlayer(ref CreatureContext me)
        {
            foreach (attempt; 0 .. 8)
            {
                const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (!player)
                    break;
                if (!inside.holds(player))
                    return player;
            }
            return me.victim;
        }

        private EntityRef summonOn(ref CreatureContext me, uint entry, EntityRef target, uint ms)
        {
            Location at;
            return me.locationOf(target, at) ? me.summon(entry, at, ms) : EntityRef.init;
        }

        private void callValKyr(ref CreatureContext me)
        {
            EntityRef[25] nearby, eligible;
            size_t pool;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
                if (player != me.victim && !me.hasAura(player, carried))
                    eligible[pool++] = player;
            const count = mode & 1 ? 3 : 1;
            foreach (i; 0 .. count)
            {
                if (!pool)
                    break;
                const pick = me.random(cast(uint) pool);
                const player = eligible[pick];
                eligible[pick] = eligible[--pool];
                auto at = me.location;
                at.x += (cast(int) i - 1) * 5;
                at.z += 7;
                if (const guard = me.summon(valkyr, at, 45_000))
                    me.signal(guard, assigned, cast(int) player.guid);
            }
        }

        private void spawnRaidAdds(ref CreatureContext me, uint entry, uint count, float radius)
        {
            import std.math : cos, sin;

            foreach (i; 0 .. count)
            {
                auto at = me.location;
                at.orientation += (i + me.random(6)) * 1.0471976f;
                at.x += radius * cos(at.orientation);
                at.y += radius * sin(at.orientation);
                me.summon(entry, at, 0, otherPlayer(me));
            }
        }

        private void clearAdds(ref CreatureContext me)
        {
            EntityRef[35] nearby;
            foreach (entry; [ghoul, shambler, sphere, ragingSpirit, valkyr, defile, vileSpirit, shadowTrap])
                foreach (add; nearby[0 .. me.creaturesNearby(entry, 160, nearby[])])
                    me.despawn(add);
        }

        void on(ref CreatureContext me, const ref Reset e) { resetFight(me); }

        private void resetFight(ref CreatureContext me)
        {
            phase = Phase.idle;
            steps.clear();
            beforeFight.stop();
            ending.stop();
            inside.restoreEveryone(me);
            me.holdCombat(on: false);
            me.reactState(Reaction.passive);
            clearAdds(me);
            me.removeAura(me.self, winter[mode]);
            me.removeAura(me.self, winterAgain[mode]);
            me.removeAura(me.self, berserk);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.deathPrevention(on: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            if (auto ally = me.creatureNearby(tirion, 125))
                me.removeAura(ally, iceLock);
            me.signalDungeon(throneRim, 1);
            me.signalDungeon(thronePlatform, 0);
            me.signalDungeon(lichKingState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            inside.restoreEveryone(me);
            clearAdds(me);
            me.signalDungeon(throneRim, 1);
            me.signalDungeon(thronePlatform, 0);
            me.signalDungeon(lichKingState, EncounterState.done);
        }
    }

    @spell("spell_icecrown_fury_of_frostmourne")
    @spellIds(fury)
    struct FuryOfFrostmourne
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.effect != 2 && !e.target.isPlayer)
                s.exclude();
        }
    }

    @spell("spell_icecrown_necrotic_plague")
    @spellIds(plagueVersions[0], plagueVersions[1], plagueVersions[2], plagueVersions[3],
        plagueJumps[0], plagueJumps[1], plagueJumps[2], plagueJumps[3])
    struct NecroticPlague
    {
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            s.setAuraValue(e.target, s.spellId, cast(int) e.stacks);
        }

        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect != 0 || !s.inCombat(e.caster))
                return;
            const mode = modeOf(s.spellId);
            const first = s.spellId == plagueVersions[mode];
            const grew = e.expired || !s.health(e.target);
            const carriedStacks = e.value > 0 ? e.value : 1;
            const nextStacks = grew ? carriedStacks + 1 : first ? 1 : carriedStacks - 1;
            if (!nextStacks)
                return;
            if (const next = nearbyHost(s, e.target, mode))
                if (s.castSpell(e.caster, plagueJumps[mode], next) == ActionResult.ok)
                {
                    s.setAuraStacks(next, plagueJumps[mode], cast(uint) nextStacks);
                    s.setAuraValue(next, plagueJumps[mode], nextStacks);
                    if (nextStacks >= 30)
                        s.signalDungeon(e.caster, featMark, CitadelFeat.greatPlague);
                    s.castSpell(e.caster, plagueSiphon, e.caster);
                }
        }

        private ubyte modeOf(uint spell)
        {
            foreach (i; 0 .. 4)
                if (spell == plagueVersions[i] || spell == plagueJumps[i])
                    return cast(ubyte) i;
            return 0;
        }

        private EntityRef nearbyHost(ref SpellContext s, EntityRef previous, ubyte mode)
        {
            EntityRef[25] nearby;
            EntityRef chosen;
            uint candidates;
            foreach (entry; [ghoul, shambler])
                foreach (unit; nearby[0 .. s.creaturesNearby(previous, entry, 10, nearby[])])
                    if (eligible(s, previous, unit, mode) && s.random(++candidates) == 0)
                        chosen = unit;
            foreach (unit; nearby[0 .. s.playersNear(previous, 10, nearby[])])
                if (eligible(s, previous, unit, mode) && s.random(++candidates) == 0)
                    chosen = unit;
            return chosen;
        }

        private bool eligible(ref SpellContext s, EntityRef previous, EntityRef who, ubyte mode)
        {
            return who != previous && s.health(who) && !s.hasAura(who, plagueJumps[mode])
                && !s.hasAura(who, plagueVersions[mode]);
        }
    }

    @creature("npc_wrath_shambling_horror")
    struct ShamblingHorror
    {
        enum Step : ubyte { shockwave, enrage }
        Schedule!Step steps;
        bool frenzied;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.shockwave, 5.seconds, 12.seconds);
            steps.every(Step.enrage, 22.seconds, 30.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.shockwave)
                me.castSelf(72_149);
            else
                me.castSelf(72_143, triggered: true);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!frenzied && e.crossed(20) && (me.askDungeon(raidMode) & 2))
            {
                frenzied = true;
                me.castSelf(72_737, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            frenzied = false;
        }
    }

    @spell("spell_icecrown_soul_reaper")
    @spellIds(reaperVersions[0], reaperVersions[1], reaperVersions[2], reaperVersions[3])
    struct SoulReaper
    {
        void on(ref SpellContext s, const ref AuraTickEnded e)
        {
            if (e.effect == 1 && e.caster.entry == lichKing && s.health(e.caster))
                s.castSpell(e.caster, 69_410, e.caster);
        }
    }

    @spell("spell_icecrown_infest")
    @spellIds(infestVersions[0], infestVersions[1], infestVersions[2], infestVersions[3])
    struct Infest
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (e.effect != 0)
                return;
            if (ulong(s.health(e.target)) * 10 > ulong(s.maxHealth(e.target)) * 9)
            {
                s.setAmount(0);
                s.removeAura(e.target, s.spellId);
            }
            else
                s.setAmount(cast(int)(e.amount * (1.15f ^^ (e.tick > 0 ? e.tick - 1 : 0))));
        }
    }
}
