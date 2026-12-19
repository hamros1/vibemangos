/**
 * Classic's Kalimdor elemental invasions. The four recurring game events own their schedules and static
 * spawns. One realm service advances each site's rift waves and remembers the lord's defeat.
 */
module dmangos.world.events.elemental;

import core.time : Duration;
import dmangos.cluster.services : Call, Service, ServiceHost, ServiceKind;
import dmangos.plaindata : decode, encode;
import dmangos.world.core.spawnbook : SpawnBook;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.creatures.deaths : DeadCreatures;
import dmangos.world.events.gameevents : EventCalendar, EventWindow;

private struct Invasion
{
    short event;
    uint lord;
    uint invader;
}

private immutable Invasion[4] invasions = [
    Invasion(11, 14454, 14455), // Air, Silithus
    Invasion(13, 14461, 14460), // Fire, Un'Goro Crater
    Invasion(38, 14457, 14458), // Water, Winterspring
    Invasion(39, 14464, 14462), // Earth, Azshara
];

private size_t siteOf(short event)
{
    foreach (i, ref site; invasions)
        if (site.event == event)
            return i;
    return invasions.length;
}

/// Values 1 through 4 are rift waves of increasing strength.
enum ubyte lordStage = 5, closedStage = 6;
enum uint elementalSaveId = 23;
private enum uint killsPerWave = 50;
private enum long waveSeconds = 3600;

struct ElementalSite
{
    long window;
    long nextWave;
    ubyte stage;
    ubyte kills;

    void advance(long now)
    {
        while (stage < lordStage && now >= nextWave)
            nextStage(nextWave);
    }

    void defeated(long now)
    {
        if (stage < lordStage && ++kills == killsPerWave)
            nextStage(now);
    }

    private void nextStage(long now)
    {
        ++stage;
        kills = 0;
        nextWave = now + waveSeconds;
    }
}

struct ElementalState
{
    ElementalSite[invasions.length] sites;
}

struct ElementalDeath
{
    short event;
    long window;
    bool lord;
}

@Service(ServiceKind.elemental)
struct ElementalHost
{
    private ElementalState state;
    long delegate() clock;
    EventWindow delegate(short, long) windowAt;
    long[invasions.length] delegate() lordDeaths;
    void delegate(string) save;
    void delegate(const ref ElementalState) announce;
    private long checkedAt, reconciledAt;
    private bool suspended;

    void restore(string saved)
    {
        import std.base64 : Base64;
        import std.exception : enforce;
        import dmangos.log : error;

        if (!saved.length)
            return;
        try
        {
            enforce(saved.length > 2 && saved[0 .. 2] == "1 ");
            const(ubyte)[] bytes = Base64.decode(saved[2 .. $]);
            decode(bytes, state);
            enforce(!bytes.length);
            foreach (ref site; state.sites)
                enforce(site.stage <= closedStage && site.kills < killsPerWave
                    && (!site.stage || (site.nextWave > 0 && site.window != 0)));
        }
        catch (Exception)
        {
            error!"Elemental Invasions suspended: unrecognized world_state row %s"(elementalSaveId);
            state = ElementalState.init;
            suspended = true;
        }
    }

    void tick(Duration)
    {
        if (suspended)
            return;
        const now = clock();
        if (now == checkedAt)
            return;
        auto next = state;
        bool lordPresent;
        foreach (i, ref site; next.sites)
        {
            const window = windowAt(invasions[i].event, now);
            if (!window.active)
                continue;
            if (site.window != window.id)
                site = ElementalSite(window.id, now + waveSeconds, 1, 0);
            site.advance(now);
            lordPresent |= site.stage == lordStage;
        }
        // The corpse and respawn are written first. A crash or lost death report between the two
        // writes must close the rifts from the durable respawn record before announcing a live lord.
        const reconcile = !checkedAt || (lordPresent && now - reconciledAt >= 60);
        if (reconcile)
        {
            const deaths = lordDeaths();
            foreach (i, ref site; next.sites)
            {
                if (!deaths[i] || deaths[i] > now)
                    continue;
                const event = invasions[i].event;
                const window = windowAt(event, now), deathWindow = windowAt(event, deaths[i]);
                if (window.active && deathWindow.active && window.id == deathWindow.id)
                    site.stage = closedStage;
            }
        }
        if (state != next)
            changed(next);
        else if (reconcile || now / 60 != checkedAt / 60)
            announce(state);
        if (reconcile)
            reconciledAt = now;
        checkedAt = now;
    }

    @Call void defeated(const ref ElementalDeath death)
    {
        if (suspended)
            return;
        const index = siteOf(death.event);
        const now = clock(), window = windowAt(death.event, now);
        if (index == invasions.length || !window.active || window.id != death.window)
            return;
        auto next = state;
        auto site = &next.sites[index];
        if (!site.stage || site.window != death.window || site.stage == closedStage)
            return;
        if (death.lord)
            site.stage = closedStage;
        else if (site.stage < lordStage)
            site.defeated(now);
        else
            return;
        changed(next);
    }

    ubyte[] saveState()
    {
        ubyte[] bytes;
        encode(bytes, state);
        return bytes;
    }

    private void changed(const ref ElementalState next)
    {
        import std.base64 : Base64;

        ubyte[] bytes;
        encode(bytes, next);
        save("1 " ~ Base64.encode(bytes).idup);
        state = next;
        announce(state);
    }
}

/// The service's most recent state on this world node. The daily calendar still gates outside the local window.
final class ElementalInvasions
{
    private WorldEnvironment world;
    private EventCalendar calendar;
    private ServiceHost services;
    private ElementalState state;
    private uint[invasions.length] lordSpawns;
    private uint[invasions.length] lordRespawnSeconds;

    this(WorldEnvironment world, EventCalendar calendar, ServiceHost services, SpawnBook spawns, DeadCreatures dead)
    {
        this.world = world;
        this.calendar = calendar;
        this.services = services;
        foreach (guid, event; world.worldData.creatureGameEvents)
        {
            const i = siteOf(event);
            if (i == invasions.length)
                continue;
            if (const spawn = spawns.creatureSpawnOf(guid))
                if (spawn.entry == invasions[i].lord)
                {
                    lordSpawns[i] = guid;
                    lordRespawnSeconds[i] = spawn.respawnSeconds;
                }
        }
        if (!world.settings.cluster.enabled && lordSpawns != typeof(lordSpawns).init)
            foreach (corpse; world.worldDatabase.loadOutdoorCorpses())
                if (isLord(corpse.spawn) && corpse.expiresAt > world.unixTime)
                    dead.outdoorCorpses[corpse.spawn] = corpse;
        services.provide!ElementalHost(&newHost);
        services.listen!(ElementalHost, ElementalState)(&heard);
    }

    bool follows(short event) const { return siteOf(event) < invasions.length; }

    bool isLord(uint guid) const
    {
        import std.algorithm.searching : canFind;
        return guid && lordSpawns[].canFind(guid);
    }

    ubyte stage(short event)
    {
        const i = siteOf(event);
        if (i == invasions.length)
            return 0;
        const window = calendar.gameEvents.windowAt(event, world.unixTime);
        return window.active && window.id == state.sites[i].window ? state.sites[i].stage : 0;
    }

    void creatureDied(Creature creature)
    {
        import dmangos.protocol.guid : counterOf, highGuidOf, HighGuid;

        if (creature.instanceId || creature.spawn.map != 1)
            return;
        const summoned = creature.summon.type != TempSpawnType.none;
        const parent = creature.summon.summoner;
        const event = summoned && highGuidOf(parent) == HighGuid.gameObject
            ? world.worldData.gameObjectGameEvents.get(counterOf(parent), cast(short) 0)
            : world.worldData.creatureGameEvents.get(creature.spawnId, cast(short) 0);
        const i = siteOf(event);
        if (i == invasions.length)
            return;
        const lord = !summoned && creature.spawnId == lordSpawns[i];
        if (!lord && (!summoned || creature.spawn.entry != invasions[i].invader))
            return;
        const window = calendar.gameEvents.windowAt(event, world.unixTime);
        if (!window.active || (lord && !world.settleWrites()))
            return;
        services.call!(ElementalHost.defeated)(ElementalDeath(event, window.id, lord));
    }

    private ElementalHost newHost(const(ubyte)[] moved)
    {
        ElementalHost host;
        if (moved.length)
            decode(moved, host.state);
        else
            host.restore(world.worldDatabase.worldState(elementalSaveId));
        host.clock = () => world.unixTime;
        host.windowAt = &calendar.gameEvents.windowAt;
        host.lordDeaths = &lordDeaths;
        host.save = (string saved) { world.worldDatabase.saveWorldState(elementalSaveId, saved); };
        host.announce = (const ref ElementalState news) { services.announce!ElementalHost(news); };
        return host;
    }

    private long[invasions.length] lordDeaths()
    {
        long[invasions.length] deaths;
        if (lordSpawns == typeof(lordSpawns).init)
            return deaths;
        const respawns = world.worldDatabase.loadCreatureRespawns();
        foreach (i, guid; lordSpawns)
            if (const until = guid in respawns)
                deaths[i] = *until - lordRespawnSeconds[i];
        return deaths;
    }

    private void heard(const ref ElementalState news)
    {
        bool spawnsChanged;
        foreach (i, ref site; news.sites)
        {
            const before = state.sites[i];
            spawnsChanged |= site.window != before.window
                || (site.stage >= lordStage && site.stage != before.stage);
        }
        state = news;
        if (spawnsChanged)
            calendar.gameEventSpawnsChanged();
    }
}

unittest
{
    long now = 100_001;
    long[invasions.length] deaths;
    string saved;
    ElementalState announced;
    ElementalHost host()
    {
        ElementalHost result;
        result.restore(saved);
        result.clock = () => now;
        result.windowAt = (short event, long time) {
            const start = time - time % 100_000;
            return EventWindow(start, start, true);
        };
        result.lordDeaths = () => deaths;
        result.save = (string text) { saved = text; };
        result.announce = (const ref ElementalState state) { announced = state; };
        return result;
    }

    auto active = host();
    active.tick(Duration.zero);
    foreach (i, ref site; invasions)
    {
        const kill = ElementalDeath(site.event, 100_000, false);
        foreach (_; 0 .. killsPerWave - 1)
            active.defeated(kill);
        assert(announced.sites[i].stage == 1 && announced.sites[i].kills == 49);
        active = host(); // interrupted during an escalation wave
        active.defeated(kill);
        assert(announced.sites[i].stage == 2 && !announced.sites[i].kills);
    }
    now += 3 * waveSeconds - 1;
    active.tick(Duration.zero);
    foreach (ref site; announced.sites)
        assert(site.stage == 4);
    ++now;
    active.tick(Duration.zero);
    foreach (ref site; announced.sites)
        assert(site.stage == lordStage);

    const firstLord = ElementalDeath(invasions[0].event, 100_000, true);
    active.defeated(firstLord);
    deaths[1] = now; // the worker recorded the death, then vanished before its report reached the host
    active = host();
    active.tick(Duration.zero);
    assert(announced.sites[0].stage == closedStage && announced.sites[1].stage == closedStage);
    assert(announced.sites[2].stage == lordStage && announced.sites[3].stage == lordStage);

    now = 200_001;
    active.tick(Duration.zero);
    const previousLord = ElementalDeath(invasions[2].event, 100_000, true);
    active.defeated(previousLord);
    foreach (ref site; announced.sites)
        assert(site.stage == 1 && site.window == 200_000);
}
