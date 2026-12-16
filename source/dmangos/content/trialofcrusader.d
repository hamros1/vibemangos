/// The Coliseum's round order, arena doors and heroic attempt count.
module dmangos.content.trialofcrusader;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import std.algorithm.searching : canFind;

static if (isWotlk)
{
    package enum Tag trialMode = tag!"trial.mode", trialRound = tag!"trial.round";
    package enum Tag trialState = tag!"trial.state", trialAttempts = tag!"trial.attempts";
    package enum Tag beginTrial = tag!"trial.ready", trialTeam = tag!"trial.horde";
    private enum uint hostEntry = 34_816, heroicHost = 35_909, wilfred = 35_458, lichKing = 16_980;
    private enum uint gormok = 34_796, acidmaw = 35_144, dreadscale = 34_799, icehowl = 34_797;
    private enum uint jaraxxus = 34_780, champions = 34_781, darkbane = 34_496, lightbane = 34_497, anubarak = 34_564;
    private enum uint mainGate = 195_647, entrance = 195_648, eastGate = 195_649, westGate = 195_650;
    private enum uint floor = 195_527, webDoor = 195_485;
    private enum uint floorKnockup = 68_193, floorNova = 68_198, corpseTeleport = 69_016;
    private enum uint triesShown = 4390, triesRemaining = 4389;
    private enum uint[4] championsCaches = [195_631, 195_632, 195_633, 195_635];
    private enum uint[8] tribute = [195_668, 195_667, 195_666, 195_665, 195_672, 195_671, 195_670, 195_669];
    private immutable Location arena = Location(563.67f, 139.57f, 393.84f, 4.71f);
    private immutable Location mainEntrance = Location(563.55f, 193.0f, 395.08f, 4.71f);

    package enum Round : ubyte { beasts, demon, champions, twins, anubarak, complete }
    package enum Tag championWon = tag!"trial.champions_win", championWiped = tag!"trial.champions_wipe";
    package enum Tag beastsDefeated = tag!"trial.beasts_defeated", berserkBeasts = tag!"trial.beasts_berserk";
    package enum Tag twinsWon = tag!"trial.twins_win", anubEngaged = tag!"trial.anub_engaged";
    package enum Tag anubReset = tag!"trial.anub_reset";

    @instance("wrath_trial_of_the_crusader")
    struct Trial
    {
        enum Step : ubyte { wave, worms, icehowl, watch, beginDemon, openFloor }
        private Round next;
        private ubyte attempts = 50;
        private bool teamChosen, horde;
        private bool floorOpen;
        @transient Schedule!Step steps;
        @transient EncounterState state;
        @transient EntityRef ramsey, main, north, east, west, ground, web, anub, vision;
        @transient EntityRef[] opponents;
        @transient ubyte released, fallen;
        @transient bool below;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (next == Round.complete)
                state = EncounterState.done;
            updateDisplay(copy);
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!teamChosen)
            {
                horde = copy.horde(e.player);
                teamChosen = true;
                copy.checkpoint();
            }
            updateDisplay(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == hostEntry || e.creature.entry == heroicHost)
                ramsey = e.creature;
            else if (e.creature.entry == lichKing)
                vision = e.creature;
            else if (e.creature.entry == anubarak && !e.summoned)
            {
                anub = e.creature;
                copy.unitFlags(anub, UnitFlag.immuneToPlayer, set: next != Round.anubarak || !floorOpen || !attempts);
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case mainGate: main = e.object; break;
            case entrance: north = e.object; break;
            case eastGate: east = e.object; break;
            case westGate: west = e.object; break;
            case floor: ground = e.object; break;
            case webDoor: web = e.object; break;
            default:
                const current = e.object.entry;
                if ((championsCaches[].canFind(current)
                    && (next <= Round.champions || current != championsCaches[copy.difficulty]))
                    || (tribute[].canFind(current) && (next != Round.complete || current != trophy(copy.difficulty))))
                    copy.despawnObject(e.object);
                return;
            }
            updateDoors(copy);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == beginTrial && e.from == ramsey)
            {
                if (state == EncounterState.notStarted && next < Round.complete && attempts)
                    begin(copy);
            }
            else if (e.id == championWon && e.from.entry == champions && next == Round.champions)
                victory(copy);
            else if (e.id == championWiped && e.from.entry == champions && next == Round.champions)
                reset(copy);
            else if (e.id == twinsWon && (e.from.entry == lightbane || e.from.entry == darkbane) && next == Round.twins)
                victory(copy);
            else if (e.id == anubEngaged && e.from == anub && next == Round.anubarak && floorOpen && attempts)
            {
                below = true;
                state = EncounterState.inProgress;
                updateDoors(copy);
                steps.every(Step.watch, 2.seconds);
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (state != EncounterState.inProgress)
                return;
            const entry = e.creature.entry;
            switch (next)
            {
            case Round.beasts: beastDied(copy, entry); break;
            case Round.demon:
                if (entry == jaraxxus)
                    victory(copy);
                break;
            case Round.anubarak:
                if (e.creature == anub)
                    victory(copy);
                break;
            default:
                break;
            }
        }

        private void beastDied(ref InstanceContext copy, uint entry)
        {
            foreach (i, beast; [gormok, acidmaw, dreadscale, icehowl])
                if (entry == beast)
                {
                    fallen |= cast(ubyte)(1u << i);
                    if (i == 0 && !(released & 2))
                        steps.after(Step.worms, 8.seconds);
                    if ((fallen & 6) == 6 && !(released & 4))
                        steps.after(Step.icehowl, 8.seconds);
                    if (fallen == 15)
                        victory(copy);
                    return;
                }
        }

        private void begin(ref InstanceContext copy)
        {
            if (next == Round.anubarak)
            {
                if (!floorOpen && !steps.pending(Step.openFloor))
                    steps.after(Step.openFloor, 7.seconds);
                return;
            }
            state = EncounterState.inProgress;
            updateDoors(copy);
            steps.after(Step.wave, 4.seconds);
            steps.every(Step.watch, 2.seconds);
        }

        private EntityRef summonOpponent(ref InstanceContext copy, uint entry, Location at)
        {
            const creature = copy.summon(entry, at);
            if (creature)
            {
                opponents ~= creature;
                copy.unitFlags(creature, UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc,
                    set: false);
            }
            return creature;
        }

        private void send(ref InstanceContext copy, uint entry, Location at)
        {
            if (const creature = summonOpponent(copy, entry, at))
                if (const target = copy.anyPlayer())
                    copy.attack(creature, target);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.wave:
                if (next == Round.beasts)
                {
                    released = 1;
                    send(copy, gormok, mainEntrance);
                    if (copy.difficulty & 2)
                        steps.after(Step.worms, 150.seconds);
                }
                else if (next == Round.demon)
                {
                    if (const summoner = copy.summon(wilfred, mainEntrance, 30_000))
                        opponents ~= summoner;
                    steps.after(Step.beginDemon, 10.seconds);
                }
                else if (next == Round.champions)
                {
                    if (const controller = copy.summon(champions, arena))
                        opponents ~= controller;
                }
                else if (next == Round.twins)
                {
                    const light = summonOpponent(copy, lightbane, arena);
                    const dark = summonOpponent(copy, darkbane, mainEntrance);
                    if (const target = copy.anyPlayer())
                    {
                        copy.attack(light, target);
                        copy.attack(dark, target);
                    }
                }
                updateDoors(copy);
                break;
            case Step.worms:
                released |= 2;
                send(copy, dreadscale, mainEntrance);
                Location at = arena;
                at.x -= 17;
                send(copy, acidmaw, at);
                if (copy.difficulty & 2)
                    steps.after(Step.icehowl, 174.seconds);
                break;
            case Step.icehowl:
                released |= 4;
                send(copy, icehowl, mainEntrance);
                break;
            case Step.watch:
                watch(copy);
                break;
            case Step.beginDemon:
                send(copy, jaraxxus, mainEntrance);
                break;
            case Step.openFloor:
                breakFloor(copy);
                break;
            }
        }

        private void breakFloor(ref InstanceContext copy)
        {
            if (vision)
            {
                copy.castSpell(vision, floorNova);
                copy.castSpell(vision, floorKnockup);
            }
            EntityRef[25] raid;
            foreach (player; raid[0 .. copy.players(raid[])])
                if (!copy.alive(player))
                    copy.teleportToSpellDestination(player, corpseTeleport);
            floorOpen = true;
            updateDoors(copy);
            if (anub)
                copy.unitFlags(anub, UnitFlag.immuneToPlayer, set: false);
            copy.checkpoint();
        }

        private void watch(ref InstanceContext copy)
        {
            EntityRef[25] raid;
            foreach (player; raid[0 .. copy.players(raid[])])
            {
                Location at;
                if (copy.alive(player) && copy.locationOf(player, at)
                    && (below ? at.z < 200 : at.z > 385 && at.distanceSq2d(arena) < 70 * 70))
                    return;
            }
            reset(copy);
        }

        private void reset(ref InstanceContext copy)
        {
            if (state != EncounterState.inProgress)
                return;
            state = EncounterState.notStarted;
            if ((copy.difficulty & 2) && attempts)
                --attempts;
            foreach (actor; opponents)
                copy.despawn(actor);
            opponents = null;
            released = fallen = 0;
            if (below && anub)
            {
                copy.signal(anub, anubReset);
                copy.unitFlags(anub, UnitFlag.immuneToPlayer, set: attempts == 0);
            }
            below = false;
            steps.clear();
            updateDisplay(copy);
            updateDoors(copy);
            copy.checkpoint();
        }

        private void victory(ref InstanceContext copy)
        {
            steps.clear();
            const cleared = next;
            next = cast(Round)(next + 1);
            copy.completeEncounter(cast(ubyte)cleared);
            copy.bindPlayers();
            state = next == Round.complete ? EncounterState.done : EncounterState.notStarted;
            opponents = null;
            if (cleared == Round.champions)
                copy.respawnObject(championsCaches[copy.difficulty], 604_800);
            if (cleared == Round.anubarak && (copy.difficulty & 2))
                copy.respawnObject(trophy(copy.difficulty), 604_800);
            updateDoors(copy);
        }

        private uint trophy(uint mode) const
        {
            const rank = attempts >= 50 ? 3 : attempts >= 45 ? 2 : attempts >= 25 ? 1 : 0;
            return tribute[rank + ((mode & 1) ? 4 : 0)];
        }

        private void updateDisplay(ref InstanceContext copy)
        {
            copy.worldState(triesShown, (copy.difficulty & 2) != 0);
            copy.worldState(triesRemaining, attempts);
        }

        private void updateDoors(ref InstanceContext copy)
        {
            const idle = state != EncounterState.inProgress;
            foreach (door; [north, east, west])
                if (door)
                    copy.door(door, idle);
            if (main)
                copy.door(main, idle);
            if (ground && floorOpen)
                copy.building(ground, DestructionState.damaged);
            if (web)
                copy.door(web, !below || idle);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            switch (e.id)
            {
            case trialMode: copy.answer(copy.difficulty); break;
            case trialRound: copy.answer(next); break;
            case trialState: copy.answer(state); break;
            case trialAttempts: copy.answer(attempts); break;
            case trialTeam: copy.answer(horde); break;
            default: break;
            }
        }
    }

    @creature("npc_wrath_barrett_ramsey")
    struct Ramsey
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (me.askDungeon(trialState) != EncounterState.notStarted || !me.askDungeon(trialAttempts))
                return;
            enum string[5] round = ["The Northrend Beasts", "Lord Jaraxxus", "The Faction Champions",
                "The Val'kyr Twins", "The descent"];
            const next = me.askDungeon(trialRound);
            if (next < 0 || next >= round.length)
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, round[next], beginTrial);
            me.sendGossip(e.player, 68, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == beginTrial)
            {
                me.closeGossip(e.player);
                me.signalDungeon(beginTrial);
            }
        }
    }
}
