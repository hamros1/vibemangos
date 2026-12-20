/// The Blood Furnace (map 542). The expansion clients supply the spell effects; the world supplies
/// The Maker's EventAI and his and Broggok's spell lists, including their heroic variants.
/// WoWWiki revisions 3199431, 3995418 and 1820277 describe Domination, the cell order and the
/// five channelers. Exact Keli'dan and channeler cooldowns are estimates cross-checked with SD2.
module dmangos.content.bloodfurnace;

import std.algorithm.searching : canFind;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

private enum : uint { maker = 17_381, broggok = 17_380, kelidan = 17_377, channeler = 17_653, cloud = 17_662 }
enum Tag pullLever = tag!"bloodfurnace.pull_lever", release = tag!"bloodfurnace.release",
    confine = tag!"bloodfurnace.confine", startIntro = tag!"bloodfurnace.start_intro",
    heroicMode = tag!"bloodfurnace.heroic_mode", cellOpen = tag!"bloodfurnace.cell_open";
private enum cells = [181_817u, 181_818u, 181_820u, 181_821u];
private enum centers = [Location(496,84,10), Location(417,84,10), Location(495,115,10), Location(418,115,10)];
private enum locked = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;

private int cellAt(Location at)
{
    foreach (i, center; centers)
        if (at.distanceSq(center) < 121) return cast(int)i;
    return -1;
}

@instance("instance_blood_furnace")
struct BloodFurnace
{
    enum Step : ubyte { wave, poison }
    Schedule!Step steps;
    EncounterState makerState, prison, ritual;
    uint wave;
    EntityRef[][4] prisoners;
    @transient EntityRef[] channels, clouds;
    @transient EntityRef[uint] doors;
    @transient EntityRef eye, breaker, lever;

    void on(ref InstanceContext copy, const ref Asked e)
    {
        switch (e.id)
        {
        case maker: copy.answer(makerState); break;
        case broggok: copy.answer(prison); break;
        case kelidan: copy.answer(ritual); break;
        case heroicMode: copy.answer(copy.heroic); break;
        case cellOpen:
            Location at;
            if (copy.locationOf(e.from, at))
            {
                const cell = cellAt(at);
                copy.answer(cell < 0 || cell < cast(int)wave);
            }
            break;
        default: break;
        }
    }

    private bool openDoor(uint entry, out bool open)
    {
        switch (entry)
        {
        case 181_811: open = makerState != EncounterState.inProgress; break;
        case 181_812: open = makerState == EncounterState.done; break;
        case 181_822: open = prison != EncounterState.inProgress; break;
        case 181_819: open = wave > 4 || prison == EncounterState.done; break;
        case 181_823, 181_766: open = ritual == EncounterState.done; break;
        default:
            foreach (i, door; cells)
                if (entry == door) { open = i < wave; return true; }
            return false;
        }
        return true;
    }

    private void update(ref InstanceContext copy)
    {
        if (lever) setLever(copy);
        foreach (entry, door; doors)
        {
            bool open;
            if (openDoor(entry, open)) copy.door(door, open);
        }
        copy.checkpoint();
    }

    private void setLever(ref InstanceContext copy)
    {
        const used = prison == EncounterState.inProgress || prison == EncounterState.done;
        copy.objectFlags(lever, used ? ObjectFlag.noInteract : 0, used ? 0 : ObjectFlag.noInteract);
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry == 181_982)
        {
            lever = e.object;
            setLever(copy);
            return;
        }
        bool open;
        if (openDoor(e.object.entry, open))
        {
            doors[e.object.entry] = e.object;
            copy.door(e.object, open);
        }
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        switch (e.creature.entry)
        {
        case broggok: eye = e.creature; break;
        case kelidan: breaker = e.creature; break;
        case channeler:
            if (!channels.canFind(e.creature)) channels ~= e.creature;
            break;
        case 17_398, 17_429:
            Location at;
            if (!copy.locationOf(e.creature, at)) return;
            const i = cellAt(at);
            if (i >= 0 && !prisoners[i].canFind(e.creature)) prisoners[i] ~= e.creature;
            break;
        case cloud:
            if (e.summoned)
            {
                clouds ~= e.creature;
                steps.after(Step.poison, 100.msecs);
            }
            break;
        default: break;
        }
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == pullLever && e.from.entry == 181_982 && prison != EncounterState.inProgress
            && prison != EncounterState.done)
        {
            prison = EncounterState.inProgress;
            copy.signal(eye, startIntro);
            advance(copy);
        }
    }

    private void advance(ref InstanceContext copy)
    {
        if (prison != EncounterState.inProgress || wave >= 5) return;
        ++wave;
        update(copy);
        if (wave == 5)
        {
            copy.signal(eye, release);
            copy.attack(eye, copy.anyPlayer());
            return;
        }
        foreach (orc; prisoners[wave-1])
        {
            copy.signal(orc, release);
            copy.attack(orc, copy.anyPlayer());
        }
        // The period accounts put a wave at about two minutes. SD2 uses 90 seconds.
        if (wave < 4 || copy.heroic) steps.after(Step.wave, 120.seconds);
    }

    void on(ref InstanceContext copy, Step step)
    {
        if (step == Step.wave) { advance(copy); return; }
        foreach (c; clouds)
        {
            copy.castSpell(c, 25_900);
            copy.castSpell(c, 19_951);
            copy.castSpell(c, copy.heroic ? 38_462 : 30_914);
        }
        clouds = null;
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        if (e.creature.entry == maker) makerState = EncounterState.inProgress;
        else if (e.creature.entry == channeler && ritual != EncounterState.inProgress)
        {
            ritual = EncounterState.inProgress;
            foreach (c; channels)
                if (c != e.creature && copy.alive(c)) copy.attack(c, e.enemy);
        }
        else return;
        update(copy);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        switch (e.creature.entry)
        {
        case maker: makerState = EncounterState.done; break;
        case broggok: prison = EncounterState.done; break;
        case kelidan: ritual = EncounterState.done; break;
        case channeler:
            if (channels.length != 5) return;
            foreach (c; channels)
                if (c != e.creature && copy.alive(c)) return;
            copy.signal(breaker, release);
            copy.attack(breaker, copy.alive(e.killer) ? e.killer : copy.anyPlayer());
            break;
        case 17_398, 17_429:
            if (prison != EncounterState.inProgress || wave < 1 || wave > 4) return;
            const members = prisoners[wave-1];
            if (!members.canFind(e.creature)) return;
            foreach (c; members)
                if (c != e.creature && copy.alive(c)) return;
            steps.cancel(Step.wave);
            advance(copy);
            return;
        default: return;
        }
        update(copy);
    }

    private void resetPrison(ref InstanceContext copy)
    {
        prison = EncounterState.failed;
        wave = 0;
        steps.cancel(Step.wave);
        foreach (group; prisoners)
            foreach (c; group)
            {
                copy.respawnCreature(c);
                copy.signal(c, confine);
            }
        copy.signal(eye, confine);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        switch (e.creature.entry)
        {
        case maker: makerState = EncounterState.failed; break;
        case 17_398, 17_429:
            bool belongs;
            foreach (group; prisoners) belongs |= group.canFind(e.creature);
            if (!belongs) return;
            goto case broggok;
        case broggok:
            if (prison != EncounterState.inProgress) return;
            resetPrison(copy);
            break;
        case channeler, kelidan:
            if (ritual != EncounterState.inProgress) return;
            ritual = EncounterState.failed;
            copy.respawnKilled(channeler);
            foreach (c; channels) copy.signal(c, confine);
            copy.signal(breaker, confine);
            break;
        default: return;
        }
        update(copy);
    }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (makerState == EncounterState.inProgress)
            makerState = copy.entryKilled(maker) ? EncounterState.done : EncounterState.failed;
        if (prison == EncounterState.inProgress)
        {
            if (copy.entryKilled(broggok)) prison = EncounterState.done;
            else resetPrison(copy);
        }
        if (ritual == EncounterState.inProgress)
        {
            ritual = copy.entryKilled(kelidan) ? EncounterState.done : EncounterState.failed;
            if (ritual == EncounterState.failed) copy.respawnKilled(channeler);
        }
        update(copy);
    }
}

@gameObject("go_prison_cell_lever")
struct CellLever
{
    void on(ref GameObjectContext lever, const ref ObjectUsed e)
    {
        lever.signalDungeon(pullLever);
        lever.consume();
    }
}

private void gate(ref CreatureContext me, bool closed)
{
    if (closed && me.inCombat) me.evade();
    me.unitFlags(locked, closed);
    me.reactState(closed ? Reaction.passive : Reaction.aggressive);
}

@creature("npc_fel_orc")
struct Prisoner
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (cellAt(me.location) >= 0) gate(me, !me.askDungeon(cellOpen));
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == confine || e.id == release) gate(me, e.id == confine);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.random(4) == 0) me.sayText(16_697 + me.random(7));
    }
}

@creature("boss_broggok")
struct Broggok
{
    void on(ref CreatureContext me, const ref Spawned e) { gate(me, true); }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == startIntro) me.sayText(15_115);
        else if (e.id == release || e.id == confine) gate(me, e.id == confine);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(14_259); }
}

@creature("boss_kelidan_the_breaker")
struct Kelidan
{
    enum Step : ubyte { volley, corruption, warning, nova }
    Schedule!Step steps;
    bool heroic, burning;

    private void meditate(ref CreatureContext me)
    {
        steps.clear();
        burning = false;
        gate(me, true);
        me.castSelf(30_935, triggered: true);
    }
    void on(ref CreatureContext me, const ref Spawned e) { meditate(me); }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == confine) { meditate(me); return; }
        if (e.id != release) return;
        me.interrupt();
        me.removeAura(me.self, 30_935);
        gate(me, false);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(15_130);
        heroic = me.askDungeon(heroicMode) != 0;
        steps.after(Step.volley, 1.seconds);
        steps.after(Step.corruption, 5.seconds);
        steps.after(Step.warning, 15.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        if (burning && step != Step.nova) { steps.after(step, retry); return; }
        final switch (step)
        {
        case Step.warning:
            me.interrupt();
            if (heroic) me.castSelf(37_370, triggered: true);
            me.sayText(15_132);
            me.castSelf(30_940, triggered: true);
            burning = true;
            steps.after(Step.nova, 5.seconds);
            steps.after(step, between(me, 20_000, 28_000));
            break;
        case Step.nova:
            burning = false;
            me.castSelf(heroic ? 37_371 : 33_775, triggered: true);
            break;
        case Step.volley:
            steps.after(step, me.castSpell(heroic ? 40_070 : 17_228) == ActionResult.ok ? between(me, 5000, 13_000)
                : retry);
            break;
        case Step.corruption:
            steps.after(step, me.castSelf(30_938) == ActionResult.ok ? between(me, 30_000, 50_000) : retry);
            break;
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_670 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_672); }
}

@creature("mob_shadowmoon_channeler")
struct Channeler
{
    enum Step : ubyte { channel, bolt, mark }
    Schedule!Step steps;
    bool heroic;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.channel, 1.seconds); }
    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        steps.after(Step.channel, 1.seconds);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.interrupt();
        me.sayText(17_673 + me.random(3));
        heroic = me.askDungeon(heroicMode) != 0;
        steps.after(Step.bolt, between(me, 1000, 2000));
        steps.after(Step.mark, between(me, 5000, 7000));
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == confine && me.inCombat) me.evade();
    }
    private void channelAcrossCircle(ref CreatureContext me)
    {
        // Connect every second vertex of the five-spawn ring, always clockwise.
        auto from = me.location;
        EntityRef[5] peers;
        EntityRef best;
        float farthest = 0;
        foreach (p; peers[0 .. me.creaturesNearby(channeler, 60, peers[])])
        {
            Location at;
            if (!me.locationOf(p, at)) continue;
            if ((from.x-326.5f)*(at.y+86) - (from.y+86)*(at.x-326.5f) <= 0) continue;
            const distance = from.distanceSq(at);
            if (distance > farthest) { best = p; farthest = distance; }
        }
        if (!best || me.castSpell(39_123, best) != ActionResult.ok) steps.after(Step.channel, 1.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.channel)
        {
            if (!me.inCombat) channelAcrossCircle(me);
        }
        else if (me.inCombat)
        {
            const mark = step == Step.mark;
            const result = me.castSpell(mark ? 30_937 : heroic ? 15_472 : 12_739, me.randomTarget());
            steps.after(step, result != ActionResult.ok ? retry : mark ? between(me, 15_000, 20_000)
                : between(me, 5000, 6000));
        }
    }
}
