/// Razorscale's air and ground phases, with the expedition's harpoon batteries.
module dmangos.content.ulduarrazorscale;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.ulduarfeats : UlduarFeat;
    import dmangos.content.ulduar : raidMode, leviathanState;

    package enum uint razorscaleEntry = 33_186;
    package enum Tag razorscaleState = tag!"ulduar.razorscale", razorscalePhase = tag!"ulduar.razorscale_phase";
    private enum Tag expeditionStart = tag!"ulduar.razorscale_start", buildHarpoons = tag!"ulduar.harpoon_build",
        firedHarpoon = tag!"ulduar.harpoon_fired", leadRazorscale = tag!"ulduar.harpoon_land",
        destroyHarpoons = tag!"ulduar.harpoon_destroy", razorscaleLanded = tag!"ulduar.razorscale_landed";
    private enum uint commanderEntry = 33_210, engineerEntry = 33_287, harpoonTrigger = 33_282;
    private enum uint brokenHarpoon = 194_565, moleMachine = 194_316;
    private enum uint[4] harpoon = [194_542, 194_541, 194_543, 194_519];
    private enum uint[4] harpoonShot = [63_658, 63_657, 63_659, 63_524];
    private enum uint harpoonTether = 62_505;
    private enum uint guardian = 33_388, watcher = 33_453, sentinel = 33_846, devouringFlame = 34_188;
    private enum uint fireball = 63_815, flameGround = 64_709, flameGroundLarge = 64_734;
    private enum uint wingBuffet = 62_666, firebolt = 62_669, fuseArmor = 64_821, fusedArmor = 64_774;
    private enum uint[2] flameBuffet = [64_016, 64_023];
    private enum uint stun = 62_794, flameBreath = 63_317, flameBreathLarge = 64_021, berserk = 47_008;
    private immutable Location dragonHome = Location(587.073f, -203.205f, 441.237f);
    private immutable Location[3] engineersAt = [
        Location(594.302f, -94.3818f, 391.6f, 4.81711f), Location(592.503f, -98.552f, 391.6f, 5.74213f),
        Location(589.533f, -95.3228f, 391.6f, 5.51524f),
    ];
    private immutable Location[4] batteries = [
        Location(571.9012f, -136.5541f, 391.5171f, 4.921829f), Location(589.9233f, -133.6223f, 391.8968f, 4.81711f),
        Location(559.1199f, -140.5058f, 391.1803f, 5.061456f), Location(606.2297f, -136.7212f, 391.1803f, 4.537859f),
    ];
    private immutable Location field = Location(585.401f, -173.543f, 391.6421f, 1.570796f);
    private immutable Location flight = Location(585.361f, -173.5592f, 456.843f, 1.526665f);

    package enum RazorStep : ubyte { repair }

    package struct Expedition
    {
        private EncounterState fight;
        private EntityRef boss, commander;
        private EntityRef[4] broken, launcher, tether;
        private EntityRef[3] engineers;
        private ubyte repaired, fired, phase;

        void restored(ref InstanceContext copy)
        {
            if (copy.entryKilled(razorscaleEntry))
                fight = EncounterState.done;
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == razorscaleEntry)
                boss = e.creature;
            else if (e.creature.entry == commanderEntry)
            {
                commander = e.creature;
                if (fight == EncounterState.notStarted)
                    setBroken(copy);
            }
        }

        private void setBroken(ref InstanceContext copy)
        {
            const count = copy.difficulty ? 4 : 2;
            foreach (i; 0 .. count)
                if (!broken[i])
                {
                    broken[i] = copy.summonObject(brokenHarpoon, batteries[i]);
                    if (broken[i])
                        copy.objectFlags(broken[i], ObjectFlag.noInteract);
                }
        }

        bool signaled(ref InstanceContext copy, ref Schedule!RazorStep steps, const ref Signal e, bool courtyardOpen)
        {
            if (e.id == expeditionStart)
            {
                if (e.from.entry == commanderEntry && copy.alive(e.from) && courtyardOpen
                    && fight == EncounterState.notStarted)
                {
                    if (!copy.alive(boss))
                    {
                        copy.loadCell(dragonHome);
                        EntityRef[1] nearby;
                        if (copy.creaturesNear(dragonHome, razorscaleEntry, 25, nearby[]))
                            boss = nearby[0];
                    }
                    if (copy.alive(boss))
                    {
                        copy.signal(boss, expeditionStart, e.value);
                        copy.sayText(e.from, 33_607); // "Be on the lookout! Mole machines will be surfacing soon ..."
                    }
                }
                return true;
            }
            if (e.id == firedHarpoon)
            {
                if (fight == EncounterState.inProgress)
                    useHarpoon(copy, e);
                return true;
            }
            if (e.from != boss)
                return false;
            switch (e.id)
            {
            case razorscaleState:
                fight = cast(EncounterState) e.value;
                if (fight != EncounterState.inProgress)
                {
                    clearBatteries(copy, steps);
                    foreach (engineer; engineers)
                        if (engineer)
                            copy.despawn(engineer);
                    engineers = typeof(engineers).init;
                    if (fight == EncounterState.notStarted)
                        setBroken(copy);
                }
                return true;
            case razorscalePhase:
                phase = cast(ubyte) e.value;
                return true;
            case razorscaleLanded:
                if (copy.alive(commander))
                    copy.sayText(commander, 33_606); // "Move quickly! She won't remain grounded for long!"
                return true;
            case buildHarpoons:
                clearBatteries(copy, steps);
                setBroken(copy);
                const again = copy.alive(engineers[0]);
                foreach (i, ref engineer; engineers)
                    if (!copy.alive(engineer))
                        engineer = copy.summon(engineerEntry, engineersAt[i]);
                // "Give us a moment to prepare to build the turrets." or "Fires out! Let's rebuild those turrets!"
                copy.sayText(engineers[0], again ? 33_821 : 33_820);
                steps.after(RazorStep.repair, 18.seconds);
                return true;
            case destroyHarpoons:
                clearBatteries(copy, steps);
                return true;
            default:
                return false;
            }
        }

        void repair(ref InstanceContext copy, ref Schedule!RazorStep steps)
        {
            if (fight != EncounterState.inProgress)
                return;
            const count = copy.difficulty ? 4 : 2;
            enum ubyte[4] largeOrder = [2, 0, 1, 3];
            const index = count == 4 ? largeOrder[repaired] : repaired;
            if (const gun = copy.summonObject(harpoon[index], batteries[index]))
            {
                launcher[index] = gun;
                if (broken[index])
                    copy.despawnObject(broken[index]);
                broken[index] = EntityRef.init;
                const engineer = engineers[repaired % engineers.length];
                if (repaired == 0 && copy.alive(engineers[0]))
                    copy.sayText(engineers[0], 33_816); // "Ready to move out, keep those dwarves off of our backs!"
                if (copy.alive(engineer))
                    copy.moveTo(engineer, batteries[index], cast(uint) repaired + 1, run: true);
                ++repaired;
            }
            if (repaired < count)
                steps.after(RazorStep.repair, 18.seconds);
        }

        private void useHarpoon(ref InstanceContext copy, const ref Signal e)
        {
            const player = EntityRef(cast(uint) e.value);
            foreach (i, gun; launcher)
                if (gun && e.from == gun)
                {
                    copy.despawnObject(gun);
                    launcher[i] = EntityRef.init;
                    if (const effect = copy.summon(harpoonTrigger, batteries[i], 32_000))
                    {
                        tether[i] = effect;
                        copy.castSpell(effect, harpoonShot[i], boss);
                        copy.castSpell(effect, harpoonTether, boss);
                    }
                    if (++fired == (copy.difficulty ? 4 : 2))
                        copy.signal(boss, leadRazorscale, cast(int) player.guid);
                    return;
                }
        }

        private void clearBatteries(ref InstanceContext copy, ref Schedule!RazorStep steps)
        {
            steps.clear();
            foreach (i, ref gun; launcher)
            {
                if (gun)
                    copy.despawnObject(gun);
                if (broken[i])
                    copy.despawnObject(broken[i]);
                if (tether[i])
                    copy.despawn(tether[i]);
                gun = broken[i] = tether[i] = EntityRef.init;
            }
            repaired = fired = 0;
        }

        bool asked(ref InstanceContext copy, const ref Asked e)
        {
            switch (e.id)
            {
            case razorscaleState: copy.answer(fight); return true;
            case razorscalePhase: copy.answer(phase); return true;
            default: return false;
            }
        }
    }

    @creature("npc_wrath_expedition_commander")
    struct Commander
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (me.askDungeon(leviathanState) != EncounterState.done
                || me.askDungeon(razorscaleState) != EncounterState.notStarted)
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, "Prepare the harpoons.", expeditionStart);
            me.sendGossip(e.player, 14_317, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == expeditionStart)
            {
                me.consume();
                me.signalDungeon(expeditionStart, cast(int) e.player.guid);
            }
        }
    }

    @gameObject("go_wrath_razorscale_harpoon")
    struct Harpoon
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            me.signalDungeon(firedHarpoon, cast(int) e.player.guid);
        }
    }

    @creature("boss_wrath_razorscale")
    struct Razorscale
    {
        enum Phase : ubyte { idle, air, restrained, ground }
        enum Step : ubyte { fireball, flame, reinforcements, breath, buffet, lift, fuse, firebolt, checkRaid, berserk,
            flameBuffet }
        Schedule!Step steps;
        Phase phase;
        bool largeRaid;
        EntityRef[] adds, fires;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.flying(on: true);
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == expeditionStart && phase == Phase.idle)
            {
                largeRaid = me.askDungeon(raidMode) != 0;
                me.signalDungeon(razorscaleState, EncounterState.inProgress);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.reactState(Reaction.defensive);
                takeFlight(me);
                me.attack(EntityRef(cast(uint) e.value));
                me.zoneCombat();
                steps.every(Step.checkRaid, 3.seconds);
                steps.after(Step.berserk, 900.seconds);
            }
            else if (e.id == leadRazorscale && phase == Phase.air)
            {
                phase = Phase.restrained;
                me.signalDungeon(razorscalePhase, phase);
                stopAttacks();
                me.moveNow(field, 1);
            }
        }

        private void takeFlight(ref CreatureContext me)
        {
            phase = Phase.air;
            me.signalDungeon(razorscalePhase, phase);
            stopAttacks();
            me.flying(on: true);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.moveNow(flight, 2); // (out of reach of swords, not of arrows)
            me.signalDungeon(buildHarpoons);
            me.signalDungeon(featMark, UlduarFeat.flewAgain);
            steps.every(Step.fireball, 3.seconds);
            steps.every(Step.flame, 9.seconds, 12.seconds);
            steps.every(Step.reinforcements, 1.seconds, 20.seconds);
        }

        private void stopAttacks()
        {
            foreach (step; [Step.fireball, Step.flame, Step.reinforcements, Step.breath,
                Step.buffet, Step.lift, Step.fuse, Step.firebolt])
                steps.cancel(step);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != 1 || phase != Phase.restrained)
                return;
            me.flying(on: false);
            me.castSelf(stun, triggered: true);
            me.signalDungeon(razorscaleLanded);
            steps.after(Step.breath, 30.seconds);
            steps.after(Step.buffet, 33.seconds);
            steps.after(Step.lift, 35.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (phase != Phase.restrained || e.after > 50)
                return;
            phase = Phase.ground;
            me.signalDungeon(razorscalePhase, phase);
            me.sayText(33_931); // "%s is grounded permanently!"
            stopAttacks();
            me.removeAura(me.self, stun);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.signalDungeon(destroyHarpoons);
            steps.every(Step.breath, 18.seconds);
            steps.every(Step.firebolt, 3.seconds, 12.seconds);
            steps.every(Step.fuse, 15.seconds, 13.seconds);
            steps.every(Step.flame, 22.seconds, 12.seconds);
            steps.every(Step.flameBuffet, 10.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.fireball:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(fireball, target, triggered: true);
                break;
            case Step.flame:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                {
                    Location at;
                    if (me.locationOf(target, at))
                        if (const fire = me.summon(devouringFlame, at, 25_000))
                            fires ~= fire;
                }
                break;
            case Step.reinforcements:
                wave(me);
                break;
            case Step.breath:
                me.removeAura(me.self, stun);
                me.sayText(33_657); // "%s takes a deep breath..."
                me.castSelf(largeRaid ? flameBreathLarge : flameBreath);
                break;
            case Step.buffet: me.castSelf(wingBuffet); break;
            case Step.lift: takeFlight(me); break;
            case Step.fuse: me.castSpell(fuseArmor, me.victim, triggered: true); break;
            case Step.flameBuffet: me.castSelf(flameBuffet[largeRaid], triggered: true); break;
            case Step.firebolt: me.castSelf(firebolt, triggered: true); break;
            case Step.checkRaid:
                EntityRef[1] nearby;
                if (!me.playersNear(180, nearby[]))
                    me.evade();
                break;
            case Step.berserk:
                me.sayText(34_057); // "%s goes into a berserker rage!"
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void wave(ref CreatureContext me)
        {
            Location at = field;
            at.x += cast(int) me.random(55) - 27;
            at.y += cast(int) me.random(36) - 9;
            me.summonObject(moleMachine, at, 14);
            enum uint[4] entries = [guardian, watcher, guardian, sentinel];
            foreach (j; 0 .. (largeRaid ? 4 : 2))
            {
                at.x += 1.8f;
                const who = me.selectTarget(Pick.random, PickFilter.player);
                if (const add = me.summon(entries[(j + me.random(4)) % entries.length], at, 45_000, who))
                    adds ~= add;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearBattle(me);
            phase = Phase.idle;
            me.signalDungeon(razorscalePhase, phase);
            me.flying(on: true);
            me.removeAura(me.self, stun);
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.signalDungeon(razorscaleState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            clearBattle(me);
            me.signalDungeon(razorscaleState, EncounterState.done);
        }

        private void clearBattle(ref CreatureContext me)
        {
            steps.clear();
            foreach (add; adds)
                me.despawn(add);
            foreach (fire; fires)
                me.despawn(fire);
            adds = fires = null;
        }
    }

    @creature("npc_wrath_razorscale_devouring_flame_stalker")
    struct DevouringFlame
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(me.askDungeon(raidMode) ? flameGroundLarge : flameGround, triggered: true);
        }
    }

    @spell("spell_ulduar_fuse_armor")
    @spellIds(fuseArmor)
    struct FuseArmor
    {
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            if (e.stacks == 5)
            {
                s.removeAura(e.target, fuseArmor);
                s.castSpell(e.caster, fusedArmor, e.target);
            }
        }
    }
}
