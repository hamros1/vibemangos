/**
 * The world's side of the conditions (`dmangos.world.data.conditions`): the world states a condition reads (a map's,
 * outdoors persisted by the realm, a battleground's, a dungeon's encounters, the war effort's and the invasion's), the
 * world script conditions, and the world state expressions. The world context makes it and answers its `ScriptWorld`
 * condition methods from it (docs/ARCHITECTURE.md, "Dependencies").
 */
module dmangos.world.data.worldconditions;

import core.time : MonoTime;
import dmangos.world.instances.battleground : Battlegrounds;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.events.gameevents : EventCalendar;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.world.core.map : Map;
import dmangos.world.events.scourge : InvasionFollower;
import dmangos.world.events.wareffort : WarEffortFollower;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.log : warning;
import dmangos.mysql : DatabaseException;

/// See the module documentation.
final class WorldConditions
{
    private WorldEnvironment env;
    private Battlegrounds battlegrounds;
    private Dungeons dungeons;
    private EventCalendar calendar;
    private WarEffortFollower warEffort;
    private InvasionFollower invasion;
    private InstanceScript delegate(uint instance) instanceScript;

    /// The outdoor world states the realm persists (by map, then id): read from the database in a cluster, and set
    /// where an outdoor script changes one.
    package(dmangos.world) int[uint][uint] outdoorWorldStates;
    private MonoTime nextOutdoorWorldStatePoll;

    ///
    this(WorldEnvironment env, Battlegrounds battlegrounds, Dungeons dungeons, EventCalendar calendar,
        WarEffortFollower warEffort, InvasionFollower invasion, InstanceScript delegate(uint instance) instanceScript)
    {
        this.env = env;
        this.battlegrounds = battlegrounds;
        this.dungeons = dungeons;
        this.calendar = calendar;
        this.warEffort = warEffort;
        this.invasion = invasion;
        this.instanceScript = instanceScript;
    }

    /// Whether condition `id` holds on `where` (no player: the world's side of it).
    bool mapConditionMet(Map where, uint id)
    {
        import dmangos.world.data.conditions : ConditionSubject;

        ConditionSubject subject;
        subject.worldCondition = &worldScript;
        subject.worldState = (uint state) => mapWorldState(where, state);
        subject.completedEncounter = (uint encounter) => encounterCompleted(where, encounter);
        if (auto instance = instanceScript(where.instanceId))
            subject.instanceCondition = &instance.condition;
        return env.worldData.npcs.conditions.satisfied(id, subject, env.clientData);
    }

    /// Reads the persisted outdoor world states again (a cluster node: another may have changed them).
    void readOutdoorWorldStates()
    {
        int[uint][uint] current;
        foreach (ref state; env.worldDatabase.loadOutdoorWorldStates(env.settings.realmId))
            current[state.map][state.id] = state.value;
        outdoorWorldStates = current;
    }

    /// Reads them again once a second, at `now` (a cluster node but the gateway).
    void pollOutdoorWorldStates(MonoTime now)
    {
        import core.time : seconds;

        if (now < nextOutdoorWorldStatePoll)
            return;
        nextOutdoorWorldStatePoll = now + 1.seconds;
        try
            readOutdoorWorldStates();
        catch (DatabaseException error)
            warning!"outdoor world states: could not refresh persisted values: %s"(error.msg);
    }

    /// World state `id` as `where` shows it.
    int mapWorldState(Map where, uint id)
    {
        if (auto value = id in where.scriptedWorldStates)
            return *value;
        if (!where.instanceId)
            if (const value = id in outdoorWorldStates.get(where.id, null))
                return *value;
        if (auto copy = battlegrounds.find(where.instanceId))
            if (copy.mapId == where.id)
                return cast(int) copy.worldStates.get(id, 0);
        auto data = env.worldData;
        if (where.instanceId)
        {
            if (where.id == 70 && id == 700001)
            {
                if (!data.annoraScorpidSpawns.length)
                    return 0;
                foreach (guid; data.annoraScorpidSpawns)
                    if (!dungeons.deadInInstance(where.instanceId, guid))
                        return 0;
                return 1;
            }
            if (const states = where.id in data.encounterCreatureByWorldState)
                if (const boss = id in *states)
                    return dungeons.entryKilledInInstance(where.instanceId, *boss);
        }
        return realmState(id);
    }

    /// Whether world state expression `expression` holds on `map`.
    bool worldStateExpressionMet(Map map, uint expression)
    {
        auto where = map;
        if (where is null)
            return false;
        const now = env.unixTime;
        // Map-wide random expressions give the same result to every worker evaluating the same second.
        const seed = cast(uint) now ^ (where.id * 31) ^ where.instanceId ^ (expression * 16777619u);
        return env.worldData.worldStateExpressions.matches(expression, id => mapWorldState(where, id),
            &calendar.gameEvents.holidayActive, now, seed);
    }

    /// Whether encounter `id` of `where`'s dungeon copy is done.
    bool encounterCompleted(Map where, uint id)
    {
        if (where.instanceId)
            if (const encounters = where.id in env.worldData.encounterCreatureById)
                if (const boss = id in *encounters)
                    return dungeons.entryKilledInInstance(where.instanceId, *boss);
        return false;
    }

    /// A realm-wide world state: the war effort's and the invasion's.
    int realmState(uint id)
    {
        import dmangos.world.events.scourge : invasionZones;
        import dmangos.world.events.wareffort : resources, worldStateDaysLeft;

        if (id == worldStateDaysLeft)
            return cast(int) warEffort.warEffort.daysLeft(env.unixTime);
        foreach (i, ref resource; resources)
        {
            if (resource.nowState == id)
                return cast(int) warEffort.warEffort.counters[i];
            if (resource.goalState == id)
                return cast(int) resource.goal;
        }
        foreach (i, ref zone; invasionZones)
        {
            if (zone.marker == id)
                return invasion.invasion.remaining(i) != 0;
            if (zone.remaining == id)
                return cast(int) invasion.invasion.remaining(i);
        }
        return 0;
    }

    /// Whether world script condition `id` is `expected`.
    bool worldScript(uint id, uint expected)
    {
        import dmangos.world.events.scourge : invasionZones;
        import dmangos.world.events.wareffort : resources, worldStateDaysLeft;

        if (id == worldStateDaysLeft)
            return warEffort.warEffort.daysLeft(env.unixTime) == expected;
        foreach (i, ref resource; resources)
            if (resource.nowState == id)
                return warEffort.warEffort.counters[i] >= resource.goal;
        foreach (i, ref zone; invasionZones)
            if (zone.marker == id)
                return invasion.invasion.remaining(i) != 0;
        return false;
    }
}
