/// Sinclari's defense, the random prisoner releases, and Cyanigosa's assault.
module dmangos.content.violethold;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint erekem = 29_315, moragg = 29_316, ichoron = 29_313, lavanthor = 29_312;
    package enum uint xevozz = 29_266, zuramat = 29_314, cyanigosa = 31_134, guard = 29_395;
    private enum uint sinclari = 30_658, portal = 30_679, elitePortal = 32_174, saboteur = 31_079;
    private enum uint defense = 30_837, crystal = 193_611, door = 191_723;
    private enum uint portalGuard = 30_660, portalKeeper = 30_695;
    private enum uint[6] prisoners = [erekem, moragg, ichoron, lavanthor, xevozz, zuramat];
    private enum uint[6] cells = [191_564, 191_606, 191_722, 191_566, 191_556, 191_565];
    private enum uint[2] guardCells = [191_562, 191_563];
    private enum uint[8] invaders = [30_661, 30_662, 30_663, 30_664, 30_666, 30_667, 30_668, 32_191];
    package enum Tag resetPrisoner = tag!"violet_hold.reset_prisoner";
    private enum Tag begin = tag!"violet_hold.start_defense", activate = tag!"violet_hold.activation_crystal";
    private enum Tag waveCount = tag!"violet_hold.wave", state = tag!"violet_hold.state";
    private enum Tag prisonerEntry = tag!"violet_hold.prisoner", integrity = tag!"violet_hold.integrity";
    private immutable Location seal = Location(1822.59, 803.93, 44.37, 0);
    private immutable Location center = Location(1886.25, 803.07, 38.42, 3.21);
    private immutable Location dragonLanding = Location(1888.32, 804.47, 38.36, 3.18);
    private immutable Location[8] portals = [Location(1877.52, 850.18, 45.37, 4.35),
        Location(1890.68, 753.42, 48.77, 1.68), Location(1936.09, 803.19, 54.10, 3.05),
        Location(1858.24, 770.24, 40.42, 0.91), Location(1907.29, 831.11, 40.22, 3.56),
        Location(1911.28, 800.97, 39.92, 3.02), Location(1926.52, 763.66, 52.36, 2.25),
        Location(1922.46, 847.07, 48.50, 3.96)];
    private immutable Location[6] quarters = [Location(1871.46, 871.04, 43.42, 5.11),
        Location(1893.90, 728.13, 47.75, 1.61), Location(1942.04, 749.52, 30.95, 2.30),
        Location(1844.56, 748.71, 38.74, 0.82), Location(1908.42, 845.85, 38.72, 4.85),
        Location(1934.15, 860.95, 47.30, 3.98)];
    private immutable Location[6] arrivals = [Location(1877.25, 851.97, 43.33, 5.11),
        Location(1889.76, 758.11, 47.67, 1.61), Location(1906.60, 788.38, 37.99, 2.30),
        Location(1862.17, 773.23, 38.75, 0.82), Location(1899.45, 832.53, 38.71, 4.85),
        Location(1923.23, 847.33, 47.16, 3.98)];

    /// What each says as its cell opens; Moragg and Lavanthor have no words.
    private enum uint[6] freedomLines = [31_328, 0, 31_330, 0, 31_337, 31_339];

    private enum HoldState : ubyte { waiting, defended, secured }

    private enum uint defenseless = 6803; // the criterion: no crystal used, the seal never touched

    @instance("wrath_the_violet_hold")
    struct VioletHold
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        enum Step : ubyte { advance, breach, assault, watch }
        ubyte defeated;
        ubyte first = ubyte.max, second = ubyte.max;
        @transient HoldState stage;
        @transient ubyte wave, strength, spentCrystals;
        @transient EntityRef front, activePortal, released, intruder;
        @transient EntityRef[6] cellDoors, inmates;
        @transient EntityRef[2] aideDoors, aides;
        @transient EntityRef[5] crystals;
        @transient EntityRef[] attackers;
        @transient Schedule!Step sequence;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (defeated & 4)
                stage = HoldState.secured;
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e) { states(copy); }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == guard)
            {
                foreach (ref spot; aides)
                    if (!spot || spot == e.creature)
                    {
                        spot = e.creature;
                        break;
                    }
                lockPrisoner(copy, e.creature, cellOpen(0));
                return;
            }
            foreach (i, entry; prisoners)
                if (e.creature.entry == entry)
                {
                    inmates[i] = e.creature;
                    lockPrisoner(copy, e.creature, cellOpen(i));
                    return;
                }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            const entry = e.object.entry;
            if (entry == door)
                front = e.object;
            else if (entry == crystal)
            {
                foreach (ref site; crystals)
                    if (!site || site == e.object)
                    {
                        site = e.object;
                        break;
                    }
            }
            else
            {
                foreach (i, cell; cells)
                    if (entry == cell)
                        cellDoors[i] = e.object;
                foreach (i, cell; guardCells)
                    if (entry == cell)
                        aideDoors[i] = e.object;
            }
            refresh(copy);
        }

        private bool cellOpen(size_t index) const
        {
            return (first == index && ((defeated & 1) || (stage == HoldState.defended && wave == 6 && released)))
                || (second == index && ((defeated & 2) || (stage == HoldState.defended && wave == 12 && released)));
        }

        private void refresh(ref InstanceContext copy)
        {
            if (front)
                copy.door(front, stage != HoldState.defended);
            foreach (i, gate; cellDoors)
                if (gate)
                    copy.door(gate, cellOpen(i));
            foreach (gate; aideDoors)
                if (gate)
                    copy.door(gate, cellOpen(0));
            foreach (i, button; crystals)
                if (button)
                {
                    const ready = stage == HoldState.defended && !(spentCrystals & (1u << i));
                    copy.objectFlags(button, ready ? 0 : ObjectFlag.noInteract, ready ? ObjectFlag.noInteract : 0);
                }
        }

        private void lockPrisoner(ref InstanceContext copy, EntityRef foe, bool open)
        {
            enum uint locked = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;
            copy.unitFlags(foe, locked, set: !open);
        }

        private void states(ref InstanceContext copy)
        {
            copy.worldState(3816, stage == HoldState.defended);
            copy.worldState(3815, strength);
            copy.worldState(3810, wave);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == begin && e.from.entry == sinclari && stage == HoldState.waiting)
                start(copy);
            else if (e.id == activate && stage == HoldState.defended)
                useCrystal(copy, e.from, EntityRef(cast(uint)e.value));
        }

        private void start(ref InstanceContext copy)
        {
            stage = HoldState.defended;
            strength = 100;
            spentCrystals = 0;
            feats.hold(defenseless);
            wave = defeated & 2 ? 12 : defeated & 1 ? 6 : 0;
            if (first == ubyte.max)
            {
                first = cast(ubyte)copy.random(cast(uint)prisoners.length);
                second = cast(ubyte)copy.random(cast(uint)prisoners.length - 1);
                if (second >= first)
                    ++second;
                copy.checkpoint();
            }
            states(copy);
            refresh(copy);
            sequence.after(Step.advance, 8.seconds);
            sequence.every(Step.watch, 3.seconds);
        }

        private void useCrystal(ref InstanceContext copy, EntityRef button, EntityRef player)
        {
            foreach (i, found; crystals)
                if (found == button && !(spentCrystals & (1u << i)))
                {
                    spentCrystals |= cast(ubyte)(1u << i);
                    feats.lose(defenseless);
                    refresh(copy);
                    if (const focus = copy.summon(defense, Location(1888.15, 803.38, 58.60, 3.07), 6000))
                        copy.castSpell(focus, 57_930);
                    foreach (actor; attackers.dup)
                        if (copy.alive(actor))
                            copy.defeatCreature(actor, player);
                    return;
                }
        }

        private void next(ref InstanceContext copy)
        {
            if (activePortal)
                copy.despawn(activePortal);
            activePortal = EntityRef.init;
            ++wave;
            states(copy);
            if (wave == 6 || wave == 12)
                sabotage(copy);
            else if (wave == 18)
                beginDragon(copy);
            else
                openPortal(copy);
        }

        private void sabotage(ref InstanceContext copy)
        {
            const slot = wave == 6 ? first : second;
            activePortal = copy.summon(portal, center, 15_000);
            intruder = copy.summon(saboteur, center, 16_000);
            if (intruder)
            {
                copy.unitFlags(intruder, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                copy.moveTo(intruder, arrivals[slot], 1, run: true);
            }
            sequence.after(Step.breach, 9.seconds);
        }

        private void releasePrisoner(ref InstanceContext copy)
        {
            const slot = wave == 6 ? first : second;
            copy.loadCell(quarters[slot]);
            released = inmates[slot];
            if (!released || !copy.alive(released))
            {
                if (released)
                    copy.respawnCreature(released);
                sequence.after(Step.breach, 4.seconds);
                return;
            }
            if (intruder)
            {
                copy.castSpell(intruder, 58_291);
                copy.despawn(intruder, 1000);
                intruder = EntityRef.init;
            }
            lockPrisoner(copy, released, open: true);
            copy.moveTo(released, arrivals[slot], 1, run: true);
            if (freedomLines[slot])
                copy.sayText(released, freedomLines[slot]);
            if (slot == 0)
                foreach (i, aide; aides)
                    if (aide)
                    {
                        lockPrisoner(copy, aide, open: true);
                        Location at = arrivals[0];
                        at.x += i == 0 ? -4 : 4;
                        copy.moveTo(aide, at, 1, run: true);
                    }
            refresh(copy);
        }

        private void openPortal(ref InstanceContext copy)
        {
            const site = copy.random(cast(uint)portals.length);
            const elite = site >= 5;
            const where = portals[site];
            activePortal = copy.summon(elite ? elitePortal : portal, where);
            const count = elite ? 4 : 3;
            foreach (i; 0 .. count)
            {
                Location at = where;
                at.x += 2 * i;
                const entry = i == 0 && !elite ? (wave & 1 ? portalKeeper : portalGuard)
                    : invaders[(wave + i) % invaders.length];
                if (const actor = copy.summon(entry, at))
                {
                    attackers ~= actor;
                    copy.moveTo(actor, seal, 1, run: true);
                }
            }
            if (!attackers.length)
                sequence.after(Step.advance, 5.seconds);
            sequence.every(Step.assault, 2.seconds);
        }

        private void beginDragon(ref InstanceContext copy)
        {
            released = copy.summon(cyanigosa, dragonLanding);
            if (released)
            {
                lockPrisoner(copy, released, open: true);
                copy.castSpell(released, 58_668);
                copy.sayText(released, 31_718);
            }
            else
            {
                --wave;
                sequence.after(Step.advance, 2.seconds);
            }
        }

        private void assaultSeal(ref InstanceContext copy)
        {
            foreach (actor; attackers)
            {
                Location at;
                if (copy.alive(actor) && copy.locationOf(actor, at) && at.distanceSq2d(seal) < 49)
                {
                    copy.castSpell(actor, 58_040);
                    feats.lose(defenseless);
                    strength = strength <= 5 ? 0 : cast(ubyte)(strength - 5);
                    if (!strength)
                    {
                        restart(copy);
                        break;
                    }
                }
            }
            states(copy);
        }

        private void restart(ref InstanceContext copy)
        {
            sequence.clear();
            foreach (actor; attackers)
                copy.despawn(actor);
            attackers = null;
            foreach (actor; [activePortal, intruder])
                if (actor)
                    copy.despawn(actor);
            activePortal = intruder = EntityRef.init;
            if (released)
            {
                const last = released;
                released = EntityRef.init;
                if (last.entry == cyanigosa)
                    copy.despawn(last);
                else
                {
                    copy.signal(last, resetPrisoner);
                    lockPrisoner(copy, last, open: false);
                    if (last.entry == erekem)
                        foreach (aide; aides)
                            if (aide)
                            {
                                if (!copy.alive(aide))
                                    copy.respawnCreature(aide);
                                else
                                    copy.signal(aide, resetPrisoner);
                                lockPrisoner(copy, aide, open: false);
                            }
                }
            }
            stage = HoldState.waiting;
            strength = wave = spentCrystals = 0;
            refresh(copy);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.advance: next(copy); break;
            case Step.breach: releasePrisoner(copy); break;
            case Step.assault: assaultSeal(copy); break;
            case Step.watch:
                EntityRef[5] players;
                foreach (player; players[0 .. copy.players(players[])])
                    if (copy.alive(player))
                        return;
                restart(copy);
                states(copy);
                break;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature == released)
            {
                released = EntityRef.init;
                const ubyte bit = wave == 6 ? 0 : wave == 12 ? 1 : 2;
                defeated |= cast(ubyte)(1u << bit);
                copy.completeEncounter(bit);
                if (bit < 2)
                    sequence.after(Step.advance, 10.seconds);
                else
                {
                    stage = HoldState.secured;
                    sequence.clear();
                    refresh(copy);
                    states(copy);
                    copy.bindPlayers();
                }
            }
            else
                foreach (i, actor; attackers)
                    if (actor == e.creature)
                    {
                        attackers[i] = attackers[$ - 1];
                        attackers.length--;
                        if (!attackers.length)
                        {
                            sequence.cancel(Step.assault);
                            sequence.after(Step.advance, 10.seconds);
                        }
                        break;
                    }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == waveCount)
                copy.answer(wave);
            else if (e.id == state)
                copy.answer(stage);
            else if (e.id == prisonerEntry)
                copy.answer(released.entry);
            else if (e.id == integrity)
                copy.answer(strength);
        }
    }

    @creature("npc_wrath_lieutenant_sinclari")
    struct Sinclari
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            const waiting = me.askDungeon(state) == HoldState.waiting;
            if (waiting)
                menu.add(GossipIcon.chat, "We are ready to defend the prison.", 1);
            me.sendGossip(e.player, waiting ? 13_853 : 13_854, menu);
        }
        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1)
                me.signalDungeon(begin);
        }
    }

    @gameObject("go_wrath_violet_hold_defense_crystal")
    struct DefenseCrystal
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            me.signalDungeon(activate, cast(int)e.player.guid);
        }
    }
}
