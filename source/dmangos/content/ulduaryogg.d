/// Yogg-Saron's guardians, visions and sanity.
module dmangos.content.ulduaryogg;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarvezax : vezaxState;
    import dmangos.scripting.encounter : between;

    package enum uint saraEntry = 33_134, yoggEntry = 33_288, brainEntry = 33_890;
    package enum Tag yoggState = tag!"ulduar.yogg", yoggPhase = tag!"ulduar.yogg_phase";
    package enum Tag chosenKeepers = tag!"ulduar.yogg_keepers", chooseKeeper = tag!"ulduar.yogg_assist";
    package enum Tag activeVision = tag!"ulduar.yogg_vision", shatteredVision = tag!"ulduar.yogg_vision_open";
    private enum Tag cloudTouched = tag!"ulduar.yogg_touch_cloud", guardianBurst = tag!"ulduar.yogg_guardian_nova";
    private enum Tag avatarPhase = tag!"ulduar.yogg_avatar_phase", brainHurt = tag!"ulduar.yogg_brain_hurt";
    private enum Tag visionKilled = tag!"ulduar.yogg_illusion_killed";
    package enum Tag visionEntered = tag!"ulduar.yogg_illusion_entered";
    package enum Tag visionExited = tag!"ulduar.yogg_illusion_exited";
    package enum Tag defeatedKeepers = tag!"ulduar.keepers_defeated";
    package enum Tag fragmentsThrown = tag!"ulduar.yogg_fragments_thrown";
    private enum uint cloud = 33_292, guardian = 33_136, crusher = 33_966, corruptor = 33_985, constrictor = 33_983;
    private enum uint illusion = 33_943, skull = 33_990, immortal = 33_988, well = 33_991;
    private enum uint deathRay = 33_881, deathOrb = 33_882, summonOrb = 63_891;
    package enum uint portal = 34_072;
    package enum uint[4] observationKeepers = [33_241, 33_213, 33_244, 33_242];
    private enum uint[4] assistants = [33_410, 33_411, 33_412, 33_413];
    private enum uint[4] keeperBuffs = [62_670, 62_650, 62_671, 62_702];
    private enum uint[4] keeperHelp = [64_169, 64_174, 65_210, 64_171];
    private enum uint restoreSanity = 63_288, lowSanity = 63_752;
    private immutable Location[4] assistantStations = [
        Location(1901.47f, -23.64f, 332.39f), Location(1956.34f, -88.19f, 330.07f),
        Location(2049.67f, -23.87f, 329.34f), Location(1957.32f, 45.11f, 331.13f),
    ];
    private enum uint sanity = 63_050, insane = 63_120, loss = 63_804, gazeDamage = 64_164;
    package enum uint returnToRoom = 63_992, exitPortal = 194_625;
    private enum uint[2] squeeze = [64_125, 64_126];
    private enum uint grip = 46_598, transform = 65_157, barrier = 63_894;
    private enum uint[2] psychosis = [63_795, 65_301];
    private enum uint malady = 63_830, maladyJump = 63_881, induceMadness = 64_059;
    private enum uint deafeningRoar = 64_189, inTheMaws = 64_184, shatteredIllusion = 64_173;
    private enum uint grimReprisal = 63_305, reprisalDamage = 64_039;
    private enum uint diminishPower = 64_145, crush = 64_146, focusedAnger = 57_688;
    private enum uint empowered = 64_161, empoweredStacks = 65_294, weakened = 64_162, drainLife = 64_159;
    private enum uint voice = 33_280; // what he whispers comes from everywhere
    package enum uint illusionRoom = 63_988; // on whoever is in one of the visions
    private enum uint shadowBeacon = 64_465, empoweringShadows = 64_468;
    private enum uint[3] visionPortal = [63_989, 63_997, 63_998];
    private immutable Location chamber = Location(1980.14f, -25.7438f, 329.396f);
    package immutable Location brainHome = Location(1981.62f, -25.8906f, 261.69f);
    private immutable Location[3] visionArrival = [
        Location(1954.14f, 21.522f, 239.718f, 2.09439f), Location(2043.12f, -25.6981f, 239.721f),
        Location(1949.13f, -80.6744f, 239.99f, 4.18879f),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(saraEntry, kill: [34_350, 34_349]),
        VoiceRule(yoggEntry, death: [34_365]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(sanity, explicitTargetEffects: 1), SpellRule(loss, explicitTargetEffects: 1),
        SpellRule(psychosis[0], explicitTargetEffects: 0b11), SpellRule(psychosis[1], explicitTargetEffects: 0b11),
        SpellRule(malady, explicitTargetEffects: 0b111), SpellRule(maladyJump, explicitTargetEffects: 0b111),
        SpellRule(shadowBeacon, explicitTargetEffects: 1), SpellRule(64_163, pulsesOnCreature: true),
        SpellRule(64_164, pulsesOnCreature: true), SpellRule(64_168, pulsesOnCreature: true),
        SpellRule(63_038, pulsesOnCreature: true), SpellRule(63_883, pulsesOnCreature: true),
        SpellRule(63_884, pulsesOnCreature: true),
            SpellRule(insane, npcCharmControlsPlayer: true, explicitTargetEffects: 0b111),
        SpellRule(65_210, explicitTargetEffects: 0b11),
        SpellRule(64_171, pulsesOnCreature: false), // (a guardian near death asks for it)
    ];

    @creature("boss_wrath_sara")
    struct Sara
    {
        enum Phase : ubyte { idle, guardians, visions, madness, done }
        enum Step : ubyte { recruit, help, mind, fear, link, tendril, portals, shatter, resume, darkness, check, rays }
        Schedule!Step steps;
        /// Her guise falls.
        static immutable Beat[] unmasking = [
            { at: 0, text: 34_351 },      // "I am the lucid dream."
            { at: 4700, text: 34_352 },   // "The monster in your nightmares."
            { at: 9500, text: 34_353 },   // "The fiend of a thousand faces."
            { at: 14_300, text: 34_356 }, // "Cower before my true form."
        ];
        Sequence!(unmasking, "unmasking") unmask;
        EntityRef avatar;
        EntityRef[] actors, doors, illusions;
        EntityRef[2] linked;
        Phase phase;
        ubyte hits, broken, vision, availableVisions = 7, mode, assistance, orbs;
        bool openVision, mindOpen;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            steps.every(Step.check, 500.msecs);
        }

        private void start(ref CreatureContext me)
        {
            phase = Phase.guardians;
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            assistance = cast(ubyte)me.askDungeon(chosenKeepers);
            foreach (i, entry; assistants)
                if (assistance & (1u << i))
                    if (const keeper = me.summon(entry, assistantStations[i]))
                        actors ~= keeper;
            me.sayText(34_346); // "The time to strike at the head of the beast will soon be upon us! ..."
            me.signalDungeon(yoggState, EncounterState.inProgress);
            me.signalDungeon(yoggPhase, phase);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                admit(me, player);
            foreach (i; 0 .. 6)
            {
                import std.math : cos, sin;

                const angle = 6.283185f * i / 6;
                Location at = chamber;
                at.x += 24 * cos(angle);
                at.y += 24 * sin(angle);
                if (const mist = me.summon(cloud, at))
                    actors ~= mist;
            }
            steps.every(Step.recruit, 6.seconds, 12.seconds);
            steps.every(Step.help, 4900.msecs, 4900.msecs);
            steps.every(Step.check, 3.seconds);
            steps.after(Step.darkness, 900.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == cloudTouched && e.from.entry == cloud && phase == Phase.guardians)
                recruit(me, locationOfCloud(me, e.from));
            else if (e.id == guardianBurst && e.from.entry == guardian && phase == Phase.guardians)
            {
                if (++hits == 8)
                {
                    steps.cancel(Step.recruit);
                    steps.cancel(Step.help);
                    unmask.start();
                    steps.after(Step.shatter, 14_500.msecs);
                }
            }
            else if (e.id == visionEntered && !e.from && phase == Phase.visions && openVision && !illusions.length)
                seedVision(me);
            else if (e.id == visionKilled && e.from.entry == illusion && phase == Phase.visions)
            {
                if (++broken == illusions.length)
                    revealBrain(me);
            }
            else if (e.id == brainHurt && e.from.entry == brainEntry && e.value <= 30 && phase == Phase.visions)
                steps.after(Step.resume, 1.msecs);
            else if (e.id == avatarPhase && e.from == avatar && e.value == Phase.done)
                victory(me);
        }

        private Location locationOfCloud(ref CreatureContext me, EntityRef mist)
        {
            Location at;
            return me.locationOf(mist, at) ? at : chamber;
        }

        private void recruit(ref CreatureContext me, Location at)
        {
            if (hits >= 8)
                return; // (her guise is falling)
            if (const add = me.summon(guardian, at))
                actors ~= add; // (it stands a second, then goes for one of them)
        }

        private EntityRef pickRaider(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            const count = me.playersNear(95, nearby[]);
            return count ? nearby[me.random(cast(uint)count)] : EntityRef.init;
        }

        /// One of those with the Sanity to bear it: Psychosis and Malady of the Mind pass over those at forty or less.
        private EntityRef pickSane(ref CreatureContext me)
        {
            enum uint floor = 40;

            EntityRef[25] nearby;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                if (me.auraStacks(player, sanity) > floor)
                    nearby[count++] = player;
            return count ? nearby[me.random(cast(uint)count)] : EntityRef.init;
        }

        private void beginVisions(ref CreatureContext me)
        {
            phase = Phase.visions;
            steps.cancel(Step.recruit);
            steps.cancel(Step.help);
            discard(me, cloud);
            avatar = me.summon(yoggEntry, chamber);
            me.signal(avatar, avatarPhase, phase);
            me.castSelf(transform, triggered: true);
            me.signalDungeon(yoggPhase, phase);
            steps.every(Step.mind, 1.msecs, 8.seconds);
            steps.every(Step.fear, 12.seconds, 21.seconds);
            steps.every(Step.link, 18.seconds, 25.seconds);
            steps.every(Step.tendril, 4.seconds, 8.seconds);
            steps.every(Step.portals, 55.seconds, 85.seconds);
            steps.every(Step.rays, 20.seconds, 22.seconds);
            orbs = 0;
        }

        private void seedVision(ref CreatureContext me)
        {
            import std.math : cos, sin;

            const count = mode ? 8 : 6;
            foreach (i; 0 .. count)
            {
                Location at = visionArrival[vision];
                const angle = 6.283185f * i / count;
                at.x += 11 * cos(angle);
                at.y += 11 * sin(angle);
                if (const puppet = me.summon(illusion, at, 60_000))
                    illusions ~= puppet;
                if (i % 2 == 0)
                {
                    at.x += 3;
                    if (const watcher = me.summon(skull, at, 60_000))
                        actors ~= watcher;
                }
            }
        }

        private void openVisions(ref CreatureContext me)
        {
            me.sayAs(avatar, 34_037); // "Portals open into %s's mind!"
            me.sayAs(avatar, 34_361); // "MADNESS WILL CONSUME YOU!"
            closePortals(me);
            foreach (add; illusions)
                me.despawn(add);
            illusions = null;
            broken = 0;
            openVision = true;
            mindOpen = false;
            me.signalDungeon(shatteredVision, 0);
            if (!availableVisions)
                availableVisions = 7;
            do
                vision = cast(ubyte)me.random(3);
            while (!(availableVisions & (1u << vision)));
            availableVisions &= cast(ubyte)~(1u << vision);
            me.signalDungeon(activeVision, vision);
            const count = mode ? 10 : 4;
            foreach (i; 0 .. count)
            {
                import std.math : cos, sin;

                Location at = chamber;
                const angle = 6.283185f * i / count;
                at.x += 27 * cos(angle);
                at.y += 27 * sin(angle);
                if (const entry = me.summon(portal, at, 60_000))
                    doors ~= entry;
            }
            steps.after(Step.shatter, 60.seconds);
        }

        private void revealBrain(ref CreatureContext me)
        {
            mindOpen = true;
            if (const brain = me.creatureNearby(brainEntry, 130))
                me.sayAs(brain, 34_294); // "The illusion shatters and a path to the central chamber opens!"
            me.signalDungeon(shatteredVision, 1);
            me.castSelf(shatteredIllusion, triggered: true);
            discard(me, crusher);
            discard(me, corruptor);
            discard(me, constrictor);
        }

        private void closePortals(ref CreatureContext me)
        {
            foreach (door; doors)
                if (me.alive(door))
                    me.despawn(door);
            doors = null;
        }

        private void beginMadness(ref CreatureContext me)
        {
            phase = Phase.madness;
            foreach (step; [Step.portals, Step.shatter, Step.tendril, Step.fear, Step.mind, Step.link, Step.rays])
                steps.cancel(step);
            discard(me, crusher);
            discard(me, corruptor);
            discard(me, constrictor);
            if (const orb = me.creatureNearby(deathOrb, 60))
                me.despawn(orb);
            closePortals(me);
            me.signalDungeon(shatteredVision, -2);
            me.signalDungeon(yoggPhase, phase);
            me.signal(avatar, avatarPhase, phase);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.recruit: recruit(me, chamber); break;
            case Step.help:
                if (const player = pickRaider(me))
                {
                    enum uint[3] gifts = [63_134, 63_138, 63_147]; // Sara's Blessing, Fervor and Anger
                    const gift = me.random(3);
                    me.castSpell(gifts[gift], player, triggered: true);
                    if (gift < 2) // "Let hatred and rage guide your blows!" and "Yes! YES! Show them no mercy! ..."
                        me.sayText(gift == 0 ? 34_345 : 34_344);
                }
                break;
            case Step.mind:
                if (const player = pickSane(me))
                {
                    me.castSpell(psychosis[mode], player, triggered: true);
                    me.sayText(34_347); // "Suffocate upon your own hate!"
                }
                break;
            case Step.fear:
                if (const player = pickSane(me))
                    me.castSpell(malady, player, triggered: true);
                break;
            case Step.link:
                EntityRef[25] near;
                const count = me.playersNear(75, near[]);
                if (count > 1)
                {
                    const first = me.random(cast(uint)count);
                    uint second = me.random(cast(uint)count - 1);
                    if (second >= first)
                        ++second;
                    linked = [near[first], near[second]];
                    me.castAs(linked[0], 63_802, linked[0], triggered: true);
                    me.castAs(linked[1], 63_802, linked[1], triggered: true);
                }
                break;
            case Step.tendril: if (!mindOpen) tentacle(me); break;
            case Step.portals: openVisions(me); break;
            case Step.shatter:
                if (phase == Phase.guardians)
                    beginVisions(me);
                else
                {
                    closePortals(me);
                    openVision = mindOpen = false;
                    me.signalDungeon(shatteredVision, -1);
                }
                break;
            case Step.resume: beginMadness(me); break;
            case Step.darkness:
                if (avatar)
                {
                    me.sayAs(avatar, 33_993); // "%s goes berserk, extinguishing all life!"
                    me.castAs(avatar, 64_166, avatar, triggered: true);
                }
                else
                    me.castSelf(64_166, triggered: true);
                break;
            case Step.rays:
                if (orbs++ % 2 == 0) // (her cry goes with every other orb)
                    me.sayText(34_348); // "Tremble, mortals, before the coming of the end!"
                me.castSelf(summonOrb, triggered: true);
                break;
            case Step.check:
                watchRaid(me);
                break;
            }
        }

        private void watchRaid(ref CreatureContext me)
        {
            if (phase == Phase.idle)
            {
                EntityRef[1] nearby;
                if (me.askDungeon(vezaxState) == EncounterState.done && me.askDungeon(yoggState) != EncounterState.done
                    && me.playersNear(45, nearby[]))
                    start(me);
                return;
            }
            if (!pickRaider(me))
            {
                reset(me);
                return;
            }
            refreshRaid(me);
            checkLinks(me);
        }

        private void admit(ref CreatureContext me, EntityRef player)
        {
            if (!me.hasAura(player, sanity) && !me.hasAura(player, insane))
            {
                me.castAs(player, sanity, player, triggered: true);
                foreach (i, buff; keeperBuffs)
                    if (assistance & (1u << i))
                        me.castAs(player, buff, player, triggered: true);
            }
        }

        private void refreshRaid(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(100, nearby[])])
            {
                Location at;
                if (me.locationOf(player, at) && at.z > 310)
                    admit(me, player);
            }
        }

        private void checkLinks(ref CreatureContext me)
        {
            if (!linked[0] || !me.hasAura(linked[0], 63_802) || !me.hasAura(linked[1], 63_802))
                return;
            Location first, second;
            if (!me.locationOf(linked[0], first) || !me.locationOf(linked[1], second)
                || first.distanceSq(second) <= 20 * 20)
                return;
            foreach (player; linked)
            {
                me.castCustom(me.self, 63_803, player, [0, 2, 0], 0b10);
                me.castCustom(me.self, loss, player, [2, 0, 0]);
            }
        }

        private void tentacle(ref CreatureContext me)
        {
            enum uint[3] entries = [crusher, corruptor, constrictor];
            const player = pickRaider(me);
            Location at;
            if (player && me.locationOf(player, at))
            {
                at.x += 3;
                if (const add = me.summon(entries[me.random(3)], at))
                {
                    actors ~= add;
                    me.attack(add, player);
                }
            }
        }

        private void discard(ref CreatureContext me, uint entry)
        {
            import std.algorithm.mutation : remove;

            foreach (actor; actors)
                if (actor.entry == entry && me.alive(actor))
                    me.despawn(actor);
            actors = actors.remove!(actor => actor.entry == entry);
        }

        private void clean(ref CreatureContext me)
        {
            steps.clear();
            if (const orb = me.creatureNearby(deathOrb, 60))
                me.despawn(orb);
            closePortals(me);
            foreach (actor; actors)
                if (me.alive(actor))
                    me.despawn(actor);
            foreach (add; illusions)
                if (me.alive(add))
                    me.despawn(add);
            actors = illusions = null;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(180, nearby[])])
            {
                foreach (aura; [sanity, insane, 63_802, lowSanity])
                    me.removeAura(player, aura);
                foreach (spell; keeperBuffs)
                    me.removeAura(player, spell);
            }
        }

        private void reset(ref CreatureContext me)
        {
            if (phase == Phase.guardians)
            {
                EntityRef[25] fallen;
                foreach (player; fallen[0 .. me.playersNear(180, fallen[])])
                    me.sayAs(me.creatureNearby(voice, 50), 34_359, player); // "Weak-minded fool!"
            }
            unmask.stop();
            phase = Phase.idle;
            hits = 0;
            openVision = mindOpen = false;
            linked[] = EntityRef.init;
            availableVisions = 7;
            if (me.alive(avatar))
                me.despawn(avatar);
            avatar = EntityRef.init;
            clean(me);
            me.removeAura(me.self, transform);
            me.signalDungeon(yoggPhase, phase);
            me.signalDungeon(yoggState, EncounterState.notStarted);
            steps.every(Step.check, 500.msecs);
        }

        private void victory(ref CreatureContext me)
        {
            phase = Phase.done;
            clean(me);
            me.signalDungeon(yoggPhase, phase);
            me.signalDungeon(yoggState, EncounterState.done);
            me.despawn(1000);
        }
    }

    @creature("boss_wrath_yogg_saron")
    struct YoggSaron
    {
        enum Step : ubyte { gaze, helpers, shout, shadows, closeMaw, rise }
        Schedule!Step steps;
        EntityRef[] guards;
        EntityRef sara;
        ubyte assistance;
        bool roaring;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(barrier, triggered: true);
            steps.after(Step.rise, 3.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != avatarPhase || e.from.entry != saraEntry)
                return;
            sara = e.from;
            if (e.value != 3)
                return;
            assistance = cast(ubyte)me.askDungeon(chosenKeepers);
            me.sayText(34_360); // "Look upon the true face of death, and know that your end comes soon!"
            me.removeAura(me.self, barrier);
            me.removeAura(me.self, shatteredIllusion); // (its stun has no end of its own)
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.setHealthPercent(30);
            me.signalDungeon(fragmentsThrown, 0);
            me.reactState(Reaction.aggressive);
            me.combatMovement(on: false);
            me.melee(on: true);
            me.zoneCombat();
            steps.after(Step.gaze, 11.seconds);
            steps.every(Step.helpers, 2.seconds, 10.seconds);
            steps.every(Step.shadows, 45.seconds, 45.seconds);
            if ((me.askDungeon(raidMode) & 1) && assistance != 15)
                steps.after(Step.shout, 20.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.rise: me.sayText(34_357); break; // "BOW DOWN BEFORE THE GOD OF DEATH!"
            case Step.gaze:
                me.castSelf(64_163, triggered: true);
                steps.after(step, between(me, 13_000, 22_000));
                break;
            case Step.helpers:
                Location at = chamber;
                at.x += cast(int)me.random(71) - 35;
                at.y += cast(int)me.random(61) - 30;
                if (const guard = me.summon(immortal, at))
                {
                    guards ~= guard;
                    if (const player = me.selectTarget(Pick.random, PickFilter.player))
                        me.attack(guard, player);
                }
                break;
            case Step.shout:
                if (me.castSelf(deafeningRoar) != ActionResult.ok) // (stunned, or at another cast)
                {
                    steps.after(Step.shout, 1.seconds);
                    break;
                }
                steps.after(Step.shout, 20.seconds);
                me.sayText(34_362); // "Eternal suffering awaits!"
                me.sayText(34_022); // "%s opens his mouth wide!"
                roaring = true;
                steps.after(Step.closeMaw, 2300.msecs); // the roar's cast
                break;
            case Step.closeMaw: roaring = false; break;
            case Step.shadows:
                foreach (guard; guards)
                    if (me.alive(guard))
                    {
                        me.sayText(34_170); // "%s prepares to unleash Empowering Shadows!"
                        me.castSpell(shadowBeacon, guard, triggered: true);
                        break;
                    }
                break;
            }
        }

        /// Val'anyr's fragments only reach the maw while it is open for the roar; else they fall back.
        void on(ref CreatureContext me, const ref SpellHit e)
        {
            enum float reach = 20;

            if (e.spell != inTheMaws)
                return;
            if (roaring && me.distanceTo(e.caster) <= reach)
                me.signalDungeon(fragmentsThrown, 1);
            else
                me.removeAura(me.self, inTheMaws);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            dismissGuards(me);
            me.signal(sara, avatarPhase, 4);
        }

        void on(ref CreatureContext me, const ref Unsummoned e) { dismissGuards(me); } // a wipe

        private void dismissGuards(ref CreatureContext me)
        {
            foreach (guard; guards)
                me.despawn(guard);
            guards = null;
        }
    }

    @creature("npc_wrath_ominous_cloud")
    struct OminousCloud
    {
        enum Step : ubyte { watch }
        Schedule!Step steps;
        bool contacted;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(63_084, triggered: true);
            steps.every(Step.watch, 500.msecs);
        }
        void on(ref CreatureContext me, Step step)
        {
            EntityRef[1] near;
            if (!me.playersNear(7, near[]))
            {
                contacted = false;
                return;
            }
            if (contacted)
                return;
            contacted = true;
            me.sayText(35_163, near[0]); // "%s begins to boil upon touching $n!"
            if (const sara = me.creatureNearby(saraEntry, 100))
                me.signal(sara, cloudTouched);
        }
    }

    @creature("npc_wrath_guardian_of_yogg_saron")
    struct YoggGuardian
    {
        enum Step : ubyte { stir, volley }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.after(Step.stir, 1.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.volley, 6.seconds, 9.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.volley)
            {
                me.castSelf(63_038);
                return;
            }
            me.reactState(Reaction.aggressive);
            EntityRef[25] nearby;
            const count = me.playersNear(95, nearby[]);
            if (count && !me.inCombat)
                me.attack(nearby[me.random(cast(uint) count)]);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.castSelf((me.askDungeon(raidMode) & 1) ? 65_719 : 62_714, triggered: true);
            if (const sara = me.creatureNearby(saraEntry, 17))
                me.signal(sara, guardianBurst);
        }
    }

    @spell("spell_ulduar_sanity")
    @spellIds(sanity, loss, psychosis[0], psychosis[1], malady, maladyJump, gazeDamage, 64_168)
    struct Sanity
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (s.spellId == sanity && e.target.isPlayer)
                s.setAuraStacks(e.target, sanity, 100);
        }
        /// The malady of one whose fear ran its course goes to another within ten yards.
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            enum float jump = 10;

            if ((s.spellId != malady && s.spellId != maladyJump) || e.effect != 1 || !e.expired)
                return;
            EntityRef[25] near;
            foreach (player; near[0 .. s.playersNear(e.target, jump, near[])])
                if (player != e.target)
                {
                    s.castSpell(e.caster, maladyJump, player);
                    return;
                }
        }
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            import std.math : cos, sin;

            if (s.spellId != gazeDamage && s.spellId != 64_168)
                return;
            const player = s.location(e.target);
            const monster = s.location(e.caster);
            if (!e.target.isPlayer || (monster.x - player.x) * cos(player.orientation)
                + (monster.y - player.y) * sin(player.orientation) <= 0)
                s.exclude();
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (s.spellId == sanity || !e.target.isPlayer || !s.hasAura(e.target, sanity))
                return;
            const stacks = s.auraStacks(e.target, sanity);
            if (s.spellId == loss && e.caster.entry == well && e.value < 0)
            {
                s.consume();
                const healed = stacks + cast(uint)-e.value;
                s.setAuraStacks(e.target, sanity, healed > 100 ? 100 : healed);
                if (healed >= 40)
                    s.removeAura(e.target, lowSanity);
                return;
            }
            uint amount = e.value > 0 && e.value < 100 ? cast(uint)e.value : 4;
            if (s.spellId == psychosis[0] || s.spellId == psychosis[1])
                amount = s.spellId == psychosis[1] ? 12 : 9;
            else if (s.spellId == malady || s.spellId == maladyJump)
                amount = 3;
            if (stacks > amount)
            {
                s.setAuraStacks(e.target, sanity, stacks - amount);
                if (stacks - amount < 40 && !s.hasAura(e.target, lowSanity))
                    s.castSpell(e.target, lowSanity, e.target);
            }
            else
            {
                s.setAuraStacks(e.target, sanity, 0);
                s.castSpell(e.caster, insane, e.target);
                if (const speaker = s.creatureNearby(e.target, voice, 200))
                    s.sayBroadcast(speaker, s.random(2) ? 34_363 : 34_364, e.target); // "Your will is no longer your own."
            }
        }
    }

    @creature("npc_wrath_descend_into_madness")
    struct Portal
    {
        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }
        void on(ref CreatureContext me, const ref SpellClicked e)
        {
            me.consume();
            if (me.askDungeon(yoggPhase) != 2)
                return;
            const room = me.askDungeon(activeVision);
            if (room >= 0 && room < visionPortal.length)
            {
                me.signalDungeon(visionEntered);
                me.castAs(e.player, visionPortal[room], e.player, triggered: true);
                me.castAs(e.player, illusionRoom, e.player, triggered: true);
                me.despawn(1);
            }
        }
    }

    @gameObject("go_wrath_flee_to_the_surface")
    struct ExitVision
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            go.signalDungeon(visionExited, cast(int)e.player.guid);
        }
    }

    @creature("boss_wrath_brain_of_yogg_saron")
    struct Brain
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.melee(on: false);
            me.deathPrevention(on: true);
        }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == shatteredVision)
            {
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: e.value <= 0);
                if (e.value == 0)
                    me.castSelf(induceMadness); // a minute's cast bar: the time there is in the vision
                else if (e.value < 0)
                    me.interrupt();
                if (e.value == -3)
                    me.setOwnHealth(me.maxHealth);
                else if (e.value < 0)
                    expelPlayers(me, e.value == -1);
            }
        }
        private void expelPlayers(ref CreatureContext me, bool madness)
        {
            Location exit;
            if (!me.spellDestination(returnToRoom, exit))
                return;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(150, nearby[])])
            {
                Location at;
                if (!me.locationOf(player, at) || at.z >= 300)
                    continue;
                if (madness)
                {
                    me.removeAura(player, sanity);
                    me.castSpell(insane, player, triggered: true);
                }
                me.teleport(player, exit);
                me.removeAura(player, illusionRoom);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after <= 30)
                if (const sara = me.creatureNearby(saraEntry, 130))
                {
                    me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                    me.signal(sara, brainHurt, e.after);
                }
        }
    }

    @creature("npc_wrath_laughing_skull")
    struct LaughingSkull
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(64_167, triggered: true);
        }
    }

    @creature("npc_wrath_yogg_saron_vision_puppets")
    struct Illusion
    {
        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(grimReprisal, triggered: true); }

        /// Grim Reprisal: "All attacks against you cause 60% of the damage taken to the attacker as well."
        void on(ref CreatureContext me, const ref Damaged e)
        {
            enum uint percent = 60;

            if (e.attacker && e.amount)
                me.castCustom(me.self, reprisalDamage, e.attacker, [cast(int) (ulong(e.amount) * percent / 100), 0, 0]);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (const sara = me.creatureNearby(saraEntry, 200))
                me.signal(sara, visionKilled);
        }
    }

    private mixin template Tentacle(uint entry)
    {
        enum Step : ubyte { spell, hold }
        Schedule!Step steps;
        EntityRef victim;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.combatMovement(on: false);
            me.castSelf(64_144, triggered: true);
            static if (entry == crusher)
            {
                me.castSelf(crush, triggered: true);
                me.castSelf(focusedAnger, triggered: true);
            }
        }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            static if (entry == constrictor)
            {
                victim = e.enemy;
                me.castCustom(victim, grip, me.self, [1, 0, 0]);
                if (me.vehicleOf(victim) == me.self)
                {
                    me.castAs(victim, squeeze[me.askDungeon(raidMode) & 1], victim, triggered: true);
                    steps.every(Step.hold, 500.msecs);
                }
            }
            else static if (entry == crusher)
                steps.every(Step.spell, 6.seconds, 5.seconds);
            else
                steps.every(Step.spell, 1.seconds, 7.seconds);
        }
        static if (entry == crusher)
            /// A blow in melee breaks its Diminish Power, and it waits before it channels it again.
            void on(ref CreatureContext me, const ref Damaged e)
            {
                if (!me.casting || !me.inMeleeReach(e.attacker))
                    return;
                me.interrupt();
                steps.every(Step.spell, 20.seconds, 5.seconds);
            }
        void on(ref CreatureContext me, Step step)
        {
            static if (entry == crusher)
            {
                if (!me.casting)
                    me.castSelf(diminishPower);
            }
            else static if (entry == corruptor)
            {
                enum uint[4] spells = [64_152, 64_153, 64_156, 64_157];
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(spells[me.random(4)], player);
            }
            else if (step == Step.hold && !squeezed(me))
                me.die(); // (Divine Shield, Ice Block and the like take its grip away, and that is its end)
        }

        static if (entry == constrictor)
            private bool squeezed(ref CreatureContext me)
            {
                return me.hasAura(victim, squeeze[0]) || me.hasAura(victim, squeeze[1]);
            }

        void on(ref CreatureContext me, const ref Died e) { release(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { release(me); }
        private void release(ref CreatureContext me)
        {
            static if (entry == constrictor)
            {
                foreach (spell; squeeze)
                    me.removeAura(victim, spell);
                me.removeAura(me.self, grip);
            }
        }
    }

    @creature("npc_wrath_crusher_tentacle")
    struct Crusher { mixin Tentacle!crusher; }
    @creature("npc_wrath_corruptor_tentacle")
    struct Corruptor { mixin Tentacle!corruptor; }
    @creature("npc_wrath_constrictor_tentacle")
    struct Constrictor { mixin Tentacle!constrictor; }

    @creature("npc_wrath_immortal_guardian")
    struct ImmortalGuardian
    {
        enum Step : ubyte { drain }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
            me.castSelf(empowered, triggered: true);
        }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.drain, 8.seconds, 25.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSpell(drainLife); }
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after <= 1 && (me.askDungeon(chosenKeepers) & 8))
            {
                me.deathPrevention(on: false);
                me.castSelf(64_172, triggered: true);
                me.despawn(1000);
            }
        }
    }

    /// An Immortal Guardian is the stronger the healthier: nine stacks at first, one less for each tenth of its health
    /// lost, and at a hundredth of it weak enough for Thorim's storm.
    @spell("spell_wrath_yogg_saron_empowered") @spellIds(empowered)
    struct GuardianStrength
    {
        enum uint most = 9;

        void on(ref SpellContext s, const ref AuraApplied e) { strengthen(s, e.target, most); }

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            const health = ulong(s.health(e.target)) * 10, whole = s.maxHealth(e.target);
            const tenths = whole ? cast(uint) ((health + whole - 1) / whole) : 0;
            strengthen(s, e.target, tenths ? tenths - 1 : 0);
        }

        private void strengthen(ref SpellContext s, EntityRef guardian, uint stacks)
        {
            if (stacks)
            {
                s.removeAura(guardian, weakened);
                if (!s.hasAura(guardian, empoweredStacks))
                    s.castSpell(guardian, empoweredStacks, guardian);
                s.setAuraStacks(guardian, empoweredStacks, stacks);
                return;
            }
            s.removeAura(guardian, empoweredStacks);
            if (ulong(s.health(guardian)) * 100 <= s.maxHealth(guardian) && !s.hasAura(guardian, weakened))
                s.castSpell(guardian, weakened, guardian);
        }
    }

    /// The beacon's ten seconds over, the shadows heal its bearer and the guardians within twenty yards of it.
    @spell("spell_wrath_yogg_saron_shadow_beacon") @spellIds(shadowBeacon)
    struct ShadowBeacon
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.expired && s.health(e.target))
                s.castSpell(e.target, empoweringShadows, e.target);
        }
    }

    @creature("boss_wrath_ulduar_observation_ring_keepers")
    struct ObservationKeeper
    {
        private enum uint[4] blessings = [34_367, 34_366, 34_368, 34_369];

        private uint bit(ref CreatureContext me)
        {
            foreach (i, entry; observationKeepers)
                if (me.self.entry == entry)
                    return 1u << i;
            return 0;
        }

        private bool canAssist(ref CreatureContext me)
        {
            const own = bit(me);
            return own && (me.askDungeon(defeatedKeepers) & own) && !(me.askDungeon(chosenKeepers) & own)
                && me.askDungeon(yoggState) == EncounterState.notStarted;
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (canAssist(me))
            {
                GossipMenu menu;
                menu.add(GossipIcon.chat, "Help us defeat Yogg-Saron.", chooseKeeper);
                me.sendGossip(e.player, 68, menu, withQuests: false);
            }
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == chooseKeeper && canAssist(me))
            {
                me.closeGossip(e.player);
                me.sayText(34_417, e.player); // "As you wish, $n."
                foreach (i, entry; observationKeepers) // "Eonar, your servant calls for your blessing!" and the like
                    if (me.self.entry == entry)
                        me.sayText(blessings[i]);
                me.signalDungeon(chooseKeeper);
            }
        }
    }

    @creature("boss_wrath_yogg_saron_keeper_assistants")
    struct AssistingKeeper
    {
        enum Step : ubyte { aid }
        Schedule!Step steps;
        ubyte kind;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            foreach (i, entry; assistants)
                if (me.self.entry == entry)
                    kind = cast(ubyte)i;
            if (kind == 1 || kind == 3)
                me.castSelf(keeperHelp[kind], triggered: true);
            if (kind == 2)
                steps.every(Step.aid, 3.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            foreach (entry; [crusher, corruptor, constrictor])
                if (const tentacle = me.creatureNearby(entry, 130))
                {
                    me.castSpell(keeperHelp[2], tentacle, triggered: true);
                    return;
                }
        }
    }

    @creature("npc_wrath_yogg_saron_sanity_well")
    struct SanityWell
    {
        enum Step : ubyte { refill }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.every(Step.refill, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(yoggState) != EncounterState.inProgress || !(me.askDungeon(chosenKeepers) & 1))
            {
                me.removeAura(me.self, restoreSanity);
                return;
            }
            if (!me.hasAura(me.self, restoreSanity))
                me.castSelf(restoreSanity, triggered: true);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(6, nearby[])])
                me.castCustom(me.self, loss, player, [-20, 0, 0]);
        }
    }

    /// The Death Orb over Sara's head. Four rays fall from it: five seconds they only show where they strike, then they
    /// burn and wander, nine yards at a time along one axis or the other, eight times.
    @creature("npc_wrath_yogg_saron_death_ray")
    struct DeathOrb
    {
        enum uint originVisual = 63_893, warningVisual = 63_882, searing = 63_883, searingVisual = 63_886;
        enum float stride = 9;
        enum ubyte strides = 8;
        enum Step : ubyte { warn, sear, wander }
        Schedule!Step steps;
        EntityRef[4] rays;
        ubyte walked;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.setFaction(Faction.hostile);
            if (me.self.entry != deathOrb)
                return;
            me.flying(on: true);
            me.castSelf(originVisual, triggered: true);
            foreach (i, ref ray; rays)
            {
                import std.math : cos, sin;

                const angle = 6.283185f * (i + me.random(100) / 100.0f) / rays.length;
                Location at = chamber;
                at.x += (14 + me.random(12)) * cos(angle);
                at.y += (14 + me.random(12)) * sin(angle);
                ray = me.summon(deathRay, at, 19_000);
                me.unitFlagsOf(ray, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            }
            steps.after(Step.warn, 1200.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.warn:
                foreach (ray; rays)
                    me.castAs(ray, warningVisual, me.self, triggered: true);
                steps.after(Step.sear, 5.seconds);
                break;
            case Step.sear:
                foreach (ray; rays)
                {
                    me.castAs(ray, searing, ray, triggered: true);
                    me.castAs(ray, searingVisual, me.self, triggered: true);
                }
                steps.every(Step.wander, 1.msecs, 1625.msecs);
                break;
            case Step.wander:
                foreach (ray; rays)
                    stroll(me, ray);
                if (++walked == strides)
                    steps.cancel(step);
                break;
            }
        }

        private void stroll(ref CreatureContext me, EntityRef ray)
        {
            Location at;
            if (!me.locationOf(ray, at))
                return;
            const way = me.random(2) ? stride : -stride;
            if (me.random(2))
                at.x += way;
            else
                at.y += way;
            me.moveCreature(ray, at, 1);
        }

        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            foreach (ray; rays)
                me.despawn(ray);
        }
    }
}
