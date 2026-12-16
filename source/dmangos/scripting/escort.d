/**
 * An escort: a creature walking its `script_waypoint` path with a player who must keep it alive and
 * stay near (or one of the player's group). It is a component, not a base class: a script holds an
 * `Escort` among its fields, starts it, and passes it its `MovementDone`s; the framework ticks it
 * with the script. It is plain data, so a creature handed to another node goes on walking
 * there (if its movement did not come along, the escort sends it on again).
 */
module dmangos.scripting.escort;

import dmangos.scripting.api;
import dmangos.scripting.state : appended;

/// See the module documentation.
struct Escort
{
    EntityRef player;       /// whom it walks with
    uint quest;             /// whose quest it is (failed if the escort fails)
    uint point;             /// the point it walks to, or waits at
    int waitLeft;           /// how long it still waits there (ms)
    bool active;
    bool waiting;
    bool run;
    bool finished;          /// it reached its last point and waited there
    float maxDistance = 50; /// the player farther than this: the escort fails
    uint despawnAfterMs;    /// over (done or failed), it goes this long after, to come back home; 0: it stays
    bool paused;            /// it stays where it is (an ambush to fight off, a scene) until unpaused
    bool runScripts;        /// it runs each point's script (`Waypoint.scriptId`) as it arrives there
    @appended uint path;    /// its path: 0 its own escort path, else that `waypoint_path` path (Ranger Lilatha's)

    /// Sets off with `player` on `quest`, walking (running) from point `from` (0: the first; a path that one of
    /// several spawns joins partway); its NPC flags go (nobody else can take it on its way).
    void start(ref CreatureContext me, EntityRef player, uint quest, bool run = false, uint from = 0)
    {
        const despawn = despawnAfterMs, distance = maxDistance, scripts = runScripts, way = path;
        this = Escort.init;
        despawnAfterMs = despawn;
        maxDistance = distance;
        runScripts = scripts;
        path = way;
        this.player = player;
        this.quest = quest;
        this.run = run;
        point = from;
        active = true;
        me.npcFlags(0);
        moveOn(me);
    }

    /// Its script's `MovementDone`: the point of the path it reached, or uint.max (not the escort's).
    uint reached(ref CreatureContext me, const ref MovementDone e)
    {
        if (!active || e.point != point)
            return uint.max;
        Waypoint w;
        me.waypointOf(path, point, w);
        waiting = true;
        waitLeft = w.waitMs;
        if (runScripts && w.scriptId)
            me.movementScript(w.scriptId);
        return point;
    }

    /// The escort fails: the player's quest with it, and the creature stops where it is.
    void fail(ref CreatureContext me)
    {
        if (!active)
            return;
        me.failQuest(player, quest);
        active = false;
        over(me);
    }

    /// Whether the player, or another of their group, is still with it: alive and near.
    bool playerNear(ref CreatureContext me)
    {
        if (me.alive(player) && me.distanceTo(player) <= maxDistance)
            return true;
        return me.groupNear(player, maxDistance);
    }

    /// Ticked with its script: waits, goes on, and fails when the player is gone.
    void tick(ref CreatureContext me, int ms)
    {
        if (!active || me.inCombat) // (a fight ends first: one fallen in it may be raised)
            return;
        if (!playerNear(me))
            return fail(me);
        if (paused)
            return;
        if (waiting)
        {
            waitLeft -= ms;
            if (waitLeft > 0)
                return;
            waiting = false;
            if (++point >= me.waypointCountOf(path))
            {
                active = false;
                finished = true;
                over(me);
                return;
            }
            return moveOn(me);
        }
        if (!me.moving)
            moveOn(me); // after a move between nodes, or a fight that left it still
    }

    /// Whether it needs ticks.
    @property bool busy() const
    {
        return active;
    }

    private void over(ref CreatureContext me)
    {
        me.restoreNpcFlags();
        if (despawnAfterMs)
            me.despawn(despawnAfterMs);
    }

    private void moveOn(ref CreatureContext me)
    {
        Waypoint w;
        if (me.waypointOf(path, point, w))
            me.moveTo(w.at, point, run);
    }
}
