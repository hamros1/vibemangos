/// Sartharion, his three drakes, and the Obsidian Sanctum's twilight portals.
module dmangos.content.obsidiansanctum;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.bitop : popcnt;

    private enum uint sartharion = 28_860, tenebron = 30_452, shadron = 30_451, vesperon = 30_449;
    private enum uint[3] drakes = [tenebron, shadron, vesperon];
    private enum uint tidalFire = 30_616, fissure = 30_641;
    private enum uint tenebronEgg = 30_882, sartharionEgg = 31_204, tenebronWhelp = 30_890, sartharionWhelp = 31_214;
    private enum uint shadronDisciple = 31_218, vesperonDisciple = 31_219, twilightPhase = 16;
    private enum uint willOfSartharion = 61_254, revenge = 60_639;
    private enum uint shift = 57_620, shiftDamage = 57_874, residue = 61_885;
    private enum uint enterPortal = 193_988, leavePortal = 193_989;
    private enum uint gift = 58_766, localGift = 57_835, torment = 58_853, localTorment = 57_948;
    private enum uint[3] power = [61_248, 58_105, 61_251];
    private enum Tag begin = tag!"obsidian.sartharion_pull", wipe = tag!"obsidian.sartharion_wipe";
    private enum Tag awake = tag!"obsidian.drake_lands", openRift = tag!"obsidian.drake_opens_rift";
    private enum Tag closeRift = tag!"obsidian.drake_closes_rift", riftOpen = tag!"obsidian.rift_open";
    private enum Tag flameWave = tag!"obsidian.flame_wave", createFissure = tag!"obsidian.fissure";
    private enum Tag regroup = tag!"obsidian.regroup";
    private enum uint sanctumTimed = 19_800;
    private enum Tag encounter = tag!"obsidian.sartharion", tier = tag!"obsidian.drakes", size = tag!"obsidian.mode";
    private immutable Location altar = Location(3246.6f, 551.3f, 58.6f, 0);
    private immutable Location[3] homes = [Location(3239.1f, 657.2f, 86.9f),
        Location(3363.1f, 525.3f, 98.4f), Location(3145.7f, 520.7f, 89.7f)];
    private immutable Location[4] portalSites = [Location(3246.47f, 515.27f, 58.62f),
        Location(3216.13f, 648.33f, 87.08f),
        Location(3383.81f, 532.52f, 96.97f), Location(3154.78f, 515.89f, 90.98f)];
    private immutable Location[3] landing = [Location(3246.4f, 565.4f, 60.8f, 4.7f),
        Location(3271.7f, 526.9f, 61.9f, 2.4f), Location(3227.3f, 533.2f, 60.0f, 0.75f)];

    immutable SpellRule[] spellRules = [
        SpellRule(willOfSartharion, explicitTargetEffects: 0b11), SpellRule(revenge, explicitTargetEffects: 0b11),
        SpellRule(gift, explicitTargetEffects: 0b11), SpellRule(localGift, explicitTargetEffects: 0b11),
        SpellRule(57_492, pulsesOnCreature: true),
        SpellRule(torment, pulsesOnCreature: true), SpellRule(localTorment, pulsesOnCreature: true),
    ];

    private ubyte bitOf(size_t index) { return cast(ubyte)(1u << index); }

    private int drakeIndex(uint entry)
    {
        foreach (i, drake; drakes)
            if (drake == entry)
                return cast(int)i;
        return -1;
    }

    immutable VoiceRule[] voiceRules = [
        VoiceRule(sartharion, aggro: [31_400], kill: [31_908, 31_909, 31_910], death: [31_341]),
        VoiceRule(tenebron, aggro: [31_993], kill: [31_994, 31_995], death: [32_000]),
        VoiceRule(shadron, aggro: [31_985], kill: [31_986, 31_987], death: [31_984]),
        VoiceRule(vesperon, aggro: [32_002], kill: [32_003, 32_004], death: [32_009]),
    ];

    /// What each drake answers Sartharion's call with, says of its breath, and the sign of its work in the twilight.
    private immutable uint[3] answers = [31_999, 31_991, 32_008], breathLines = [31_996, 31_988, 32_005];
    private immutable uint[3] twilightSigns = [32_959, 32_958, 32_960];

    @instance("wrath_obsidian_sanctum")
    struct Sanctum
    {
        enum Step : ubyte { firstDrake, secondDrake, thirdDrake, tenebronRift, shadronRift, vesperonRift }
        private bool completed;
        private ubyte survivingLoot;
        @transient EncounterState state;
        @transient Schedule!Step steps;
        @transient EntityRef dragon;
        @transient EntityRef[3] nativeDrakes, joined;
        @transient EntityRef[][3] riftActors;
        @transient EntityRef[4] portals;
        @transient EntityRef[] hazards;
        @transient ubyte called, living, atPull, open;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (completed)
                state = EncounterState.done;
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == sartharion)
                dragon = e.creature;
            const index = drakeIndex(e.creature.entry);
            if (index >= 0 && !e.summoned)
            {
                nativeDrakes[index] = e.creature;
                if (state == EncounterState.inProgress)
                    lockDrake(copy, index);
                else if (completed)
                    copy.despawn(e.creature);
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            if (e.object.entry != enterPortal)
                return;
            Location at;
            if (copy.locationOf(e.object, at))
                foreach (i, location; portalSites)
                    if (at.distanceSq2d(location) < 4)
                    {
                        portals[i] = e.object;
                        updatePortals(copy);
                        break;
                    }
        }

        private void lockDrake(ref InstanceContext copy, int index)
        {
            if (const drake = nativeDrakes[index])
            {
                copy.unitFlags(drake, UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
                copy.keepLoaded(drake, on: true);
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.from == dragon && e.id == begin && state == EncounterState.notStarted)
                start(copy);
            else if (e.from == dragon && e.id == wipe && state == EncounterState.inProgress)
                reset(copy);
            else if (e.from == dragon && e.id == flameWave && state == EncounterState.inProgress)
                launchWave(copy, e.value != 0);
            else
            {
                const index = drakeIndex(e.from.entry);
                if (index < 0 || state == EncounterState.done)
                    return;
                if (e.id == openRift)
                    openPortal(copy, index, e.from);
                else if (e.id == closeRift)
                    closePortal(copy, index);
                else if (e.id == createFissure)
                {
                    Location at;
                    if (copy.locationOf(EntityRef(cast(uint)e.value), at))
                        rememberHazard(copy, fissure, at, 8000);
                }
            }
        }

        private void start(ref InstanceContext copy)
        {
            state = EncounterState.inProgress;
            copy.startTimedAchievements(sanctumTimed); // ("Less Is More" and the Volcano's: the engine judges them)
            foreach (i, entry; drakes)
                if (!copy.entryKilled(entry))
                {
                    living |= bitOf(i);
                    copy.loadCell(homes[i]);
                    lockDrake(copy, cast(int)i);
                }
            atPull = living;
            if (living)
                copy.castSpell(dragon, willOfSartharion);
            steps.after(Step.firstDrake, 30.seconds);
            steps.after(Step.secondDrake, 75.seconds);
            steps.after(Step.thirdDrake, 120.seconds);
        }

        private void callDrake(ref InstanceContext copy, int index)
        {
            const bit = bitOf(index);
            if (!(living & bit) || (called & bit))
                return;
            EntityRef drake = nativeDrakes[index];
            if (!drake)
                drake = copy.summonPhased(drakes[index], landing[index], 1);
            if (!drake)
                return;
            called |= bit;
            joined[index] = drake;
            // "Tenebron! The eggs are yours to protect as well!" "Shadron! Come to me! ..." "Vesperon, the clutch ..."
            enum uint[3] summons = [31_319, 31_318, 31_320];
            copy.sayText(dragon, summons[index]);
            copy.castSpell(dragon, willOfSartharion, drake);
            copy.signal(drake, awake, index);
        }

        void on(ref InstanceContext copy, Step step)
        {
            if (step < Step.tenebronRift)
                callDrake(copy, cast(int)step);
            else
            {
                const index = cast(int)step - Step.tenebronRift;
                if (index == 0)
                    hatchEggs(copy);
                closePortal(copy, index);
            }
        }

        private void rememberHazard(ref InstanceContext copy, uint entry, Location at, uint duration)
        {
            if (const actor = copy.summonPhased(entry, at, 1, duration))
                hazards ~= actor;
        }

        private void launchWave(ref InstanceContext copy, bool west)
        {
            Location at = Location(west ? 3200 : 3289, west ? 491.2f : 511.7f, 57.15f, west ? 0 : 3.141593f);
            foreach (_; 0 .. (west ? 3 : 2))
            {
                rememberHazard(copy, tidalFire, at, 20_000);
                at.y += 41;
            }
        }

        private uint portalIndex(int index) const
        {
            return state == EncounterState.inProgress ? 0 : cast(uint)(index + 1);
        }

        private void openPortal(ref InstanceContext copy, int index, EntityRef caller)
        {
            const bit = bitOf(index);
            if (open & bit)
                return;
            const site = portalIndex(index);
            const center = portalSites[site];
            copy.loadCell(center);
            open |= bit;
            steps.after(cast(Step)(Step.tenebronRift + index), 26.seconds);
            if (index == 0)
                createEggs(copy, center, site == 0);
            else
            {
                const disciple = index == 1 ? shadronDisciple : vesperonDisciple;
                Location at = center;
                at.x += 8;
                if (const acolyte = copy.summonPhased(disciple, at, twilightPhase))
                    riftActors[index] ~= acolyte;
                const shielded = index == 1 && site == 0 ? dragon : caller;
                const spell = index == 1 ? (site == 0 ? gift : localGift) : (site == 0 ? torment : localTorment);
                if (shielded)
                    copy.castSpell(shielded, spell);
            }
            updatePortals(copy);
        }

        private void createEggs(ref InstanceContext copy, Location center, bool inMainRoom)
        {
            foreach (i; 0 .. 6)
            {
                Location at = center;
                at.x += i < 3 ? 5 : 10;
                at.y += (i % 3 - 1) * 4;
                if (const egg = copy.summonPhased(inMainRoom ? sartharionEgg : tenebronEgg, at, twilightPhase))
                    riftActors[0] ~= egg;
            }
        }

        private void hatchEggs(ref InstanceContext copy)
        {
            foreach (egg; riftActors[0])
            {
                Location at;
                if (egg && copy.alive(egg) && copy.locationOf(egg, at))
                    if (const whelp = copy.summonPhased(portalIndex(0) == 0 ? sartharionWhelp : tenebronWhelp,
                        at, 1, attack: copy.anyPlayer()))
                        hazards ~= whelp;
            }
        }

        private void closePortal(ref InstanceContext copy, int index)
        {
            if (!(open & bitOf(index)))
                return;
            open &= cast(ubyte)~bitOf(index);
            steps.cancel(cast(Step)(Step.tenebronRift + index));
            foreach (actor; riftActors[index])
                if (actor)
                    copy.despawn(actor);
            riftActors[index] = null;
            if (index == 1)
            {
                if (dragon)
                    copy.removeAura(dragon, gift);
                if (nativeDrakes[index])
                    copy.removeAura(nativeDrakes[index], localGift);
            }
            else if (index == 2 && nativeDrakes[index])
                foreach (spell; [torment, localTorment])
                    copy.removeAura(nativeDrakes[index], spell);
            if (!open)
                returnRaid(copy);
            updatePortals(copy);
        }

        private void updatePortals(ref InstanceContext copy)
        {
            foreach (i, portal; portals)
                if (portal)
                {
                    const available = i == 0 ? (state == EncounterState.inProgress && open)
                        : (state != EncounterState.inProgress && (open & bitOf(i - 1)));
                    copy.objectFlags(portal, available ? 0 : ObjectFlag.noInteract, available ? ObjectFlag.noInteract
                        : 0);
                }
        }

        private void returnRaid(ref InstanceContext copy)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. copy.players(nearby[])])
                if (copy.hasAura(player, shift))
                {
                    copy.removeAura(player, shift);
                    copy.removeAura(player, shiftDamage);
                    copy.castSpell(player, residue, player);
                }
        }

        private void clearRoom(ref InstanceContext copy)
        {
            foreach (index; 0 .. 3)
                closePortal(copy, index);
            steps.clear();
            foreach (actor; hazards)
                copy.despawn(actor);
            hazards = null;
        }

        private void reset(ref InstanceContext copy)
        {
            clearRoom(copy);
            state = EncounterState.notStarted;
            foreach (i, drake; joined)
            {
                if (drake && drake != nativeDrakes[i])
                    copy.despawn(drake);
                const original = nativeDrakes[i];
                if (!original)
                    continue;
                if ((atPull & bitOf(i)) && !copy.alive(original))
                    copy.respawnCreature(original);
                copy.unitFlags(original, UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                copy.keepLoaded(original, on: false);
                copy.signal(original, regroup);
            }
            joined = joined.init;
            called = living = atPull = 0;
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature == dragon && state == EncounterState.inProgress)
            {
                survivingLoot = cast(ubyte)popcnt(cast(uint)atPull);
                done(copy);
                return;
            }
            const drake = drakeIndex(e.creature.entry);
            if (drake >= 0 && e.creature == joined[drake])
            {
                living &= cast(ubyte)~bitOf(drake);
                copy.castSpell(dragon, revenge);
            }
            foreach (index, ref actors; riftActors)
                foreach (ref actor; actors)
                    if (actor == e.creature)
                    {
                        actor = EntityRef.init;
                        if (!anyLiving(copy, actors))
                            closePortal(copy, cast(int)index);
                        return;
                    }
        }

        private bool anyLiving(ref InstanceContext copy, const(EntityRef)[] group)
        {
            foreach (actor; group)
                if (actor && copy.alive(actor))
                    return true;
            return false;
        }

        private void done(ref InstanceContext copy)
        {
            completed = true;
            clearRoom(copy);
            state = EncounterState.done;
            foreach (i, drake; joined)
            {
                if (drake && drake != nativeDrakes[i])
                    copy.despawn(drake);
                if (nativeDrakes[i])
                    copy.despawn(nativeDrakes[i]);
            }
            copy.completeEncounter(3);
            copy.bindPlayers();
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            const lootTier = state == EncounterState.inProgress ? popcnt(cast(uint)atPull) : survivingLoot;
            switch (e.id)
            {
            case encounter: copy.answer(state); break;
            case tier: copy.answer(lootTier); break;
            case size: copy.answer(copy.difficulty); break;
            case riftOpen: copy.answer(open); break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            // "With at least one", two, "all three Twilight Drakes still alive, engage and defeat ...": 10, 25 players.
            const asked = e.id == 7328 || e.id == 7331 ? 1 : e.id == 7329 || e.id == 7332 ? 2
                : e.id == 7330 || e.id == 7333 ? 3 : e.id >= 6151 && e.id <= 6153 ? e.id - 6150 : 0;
            if (asked)
            {
                const lootTier = state == EncounterState.inProgress ? popcnt(cast(uint)atPull) : survivingLoot;
                copy.answer(lootTier >= asked);
            }
        }
    }

    @creature("boss_wrath_sartharion")
    struct Sartharion
    {
        enum Step : ubyte { breath, cleave, tail, flameWall, lavaStrike, enrage }
        Schedule!Step steps;
        bool frenzy, large;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            large = me.askDungeon(size) != 0;
            me.signalDungeon(begin);
            me.zoneCombat();
            steps.every(Step.breath, 16.seconds, 25.seconds);
            steps.every(Step.cleave, 7.seconds, 10.seconds);
            steps.every(Step.tail, 12.seconds, 19.seconds);
            steps.every(Step.flameWall, 28.seconds, 30.seconds);
            steps.every(Step.lavaStrike, 5.seconds, 7.seconds);
            steps.after(Step.enrage, 900.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after <= 10 && !frenzy)
            {
                frenzy = true;
                steps.every(Step.lavaStrike, 1.seconds, 2.seconds);
            }
            if (e.crossed(35))
                foreach (drake; drakes)
                    if (const ally = me.creatureNearby(drake, 85))
                        me.castAs(ally, 61_632, ally, triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath:
                me.sayText(31_907); // "Burn, you miserable wretches!"
                me.castSpell(large ? 58_956 : 56_908);
                break;
            case Step.cleave: me.castSpell(56_909); break;
            case Step.tail: me.castSelf(large ? 58_957 : 56_910); break;
            case Step.flameWall:
                me.sayText(31_362); // "The lava surrounding %s churns!"
                me.signalDungeon(flameWave, cast(int)me.random(2));
                break;
            case Step.lavaStrike:
                if (me.random(6) == 0)
                    me.sayOneOf(31_363, 31_904, 31_905, 31_906); // "Such flammable little insects...." and the like
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(57_571, target, triggered: true);
                break;
            case Step.enrage:
                me.sayText(31_368); // "This pathetic siege ends NOW!"
                me.castSelf(56_916, triggered: true);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            frenzy = false;
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            me.signalDungeon(wipe);
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("boss_wrath_tenebron", "boss_wrath_shadron", "boss_wrath_vesperon")
    struct Drake
    {
        enum Step : ubyte { breath, shadowFissure, portal }
        Schedule!Step steps;
        int index = -1;
        Location roost; /// where it was when Sartharion called it
        bool away;

        void on(ref CreatureContext me, const ref Spawned e) { index = drakeIndex(me.self.entry); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == regroup)
            {
                if (me.inCombat)
                    me.evade();
                else
                    goHome(me);
                return;
            }
            if (e.id != awake || index < 0)
                return;
            if (!away)
                roost = me.location;
            away = true;
            me.sayText(answers[index]);
            me.flying(on: true);
            me.moveNow(landing[index], 1);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1)
            {
                me.flying(on: false);
                me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.zoneCombat();
                if (const target = me.selectTarget(Pick.nearest, PickFilter.player))
                    me.attack(target);
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.breath, 12.seconds, 20.seconds);
            steps.every(Step.shadowFissure, 6.seconds, 12.seconds);
            steps.every(Step.portal, 18.seconds, 45.seconds);
            if (me.askDungeon(encounter) == EncounterState.inProgress)
                me.castSelf(power[index], triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath:
                if (index >= 0)
                    me.sayText(breathLines[index]);
                me.castSpell(me.askDungeon(size) != 0 ? 59_126 : 57_570);
                break;
            case Step.shadowFissure:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.signalDungeon(createFissure, cast(int)target.guid);
                break;
            case Step.portal:
                me.sayText(32_554); // "%s begins to open a Twilight Portal!"
                if (index >= 0)
                    me.sayText(twilightSigns[index]);
                me.signalDungeon(openRift);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            close(me);
            goHome(me);
        }
        void on(ref CreatureContext me, const ref Died e) { close(me); }

        /// Its fight began beside Sartharion, so evading leaves it there: back to its own island.
        private void goHome(ref CreatureContext me)
        {
            if (!away)
                return;
            away = false;
            me.flying(on: false);
            me.teleport(roost);
        }

        private void close(ref CreatureContext me)
        {
            steps.clear();
            me.signalDungeon(closeRift);
        }
    }

    @creature("npc_wrath_twilight_whelp")
    struct TwilightWhelp
    {
        enum Step : ubyte { claw }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.claw, 7.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(60_708); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_twilight_egg")
    struct TwilightEgg
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }
    }

    @creature("npc_wrath_flame_tsunami")
    struct FlameWall
    {
        enum Step : ubyte { move }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(57_494, triggered: true);
            me.castSelf(57_492, triggered: true);
            steps.after(Step.move, 3.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            Location end = me.location;
            end.x = end.x < altar.x ? 3289 : 3200;
            me.moveNow(end, 1);
        }
        void on(ref CreatureContext me, const ref MovementDone e) { me.despawn(1); }
    }

    @creature("npc_wrath_twilight_fissure")
    struct TwilightFissure
    {
        enum Step : ubyte { burst }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.after(Step.burst, 5.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(me.askDungeon(size) != 0 ? 59_128 : 57_581, triggered: true);
            me.despawn(1000);
        }
    }

    @gameObject("go_wrath_obsidian_portal")
    struct TwilightPortal
    {
        void on(ref GameObjectContext portal, const ref ObjectUsed e)
        {
            portal.consume();
            if (portal.self.entry == leavePortal)
                portal.castSpell(e.player, 61_187, e.player);
            else if (portal.askDungeon(riftOpen) > 0)
                portal.castSpell(e.player, shift, e.player);
        }
    }

    @spell("spell_obsidian_leave_twilight")
    @spellIds(61_187)
    struct LeaveTwilight
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (!e.target.isPlayer)
                return;
            s.removeAura(e.target, shift);
            s.removeAura(e.target, shiftDamage);
            s.castSpell(e.target, residue, e.target);
        }
    }
}
