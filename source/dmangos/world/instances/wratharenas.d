/**
 * 3.3.5a's two arenas with a floor of their own: the Dalaran Sewers, whose pipes flush the players out and whose
 * waterfall comes and goes, and the Ring of Valor, whose lifts bring both sides up and whose pillars take turns.
 *
 * What stands where, and which pillars are up first, is the client's data (each lift's and pillar's frames in
 * `TransportAnimation.dbc` end at the height of its collision object); the times are TrinityCore's, cross-checked with
 * the frames where they say.
 */
module dmangos.world.instances.wratharenas;

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.typecons : Flag, No, Yes;

import core.time : Duration, msecs, seconds;

import dmangos.world.creatures.creature : Creature;
import dmangos.world.instances.arena : ArenaRules;
import dmangos.world.instances.battleground : Battleground;
import dmangos.world.instances.battlegroundstate : BattlegroundState;
import dmangos.world.instances.bgqueue : BattlegroundStatus;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;

/// Map 617. See the module documentation.
final class SewersRules : ArenaRules
{
    private
    {
        enum uint goWaterfall = 191_877, goWaterfallWall = 194_395;
        enum uint npcWaterSpout = 28_567;
        enum uint spellFlush = 57_405, spellWaterSpout = 58_873;
        /// Between the two pipes' spouts, at their ends of the map, and the waterfall's, in its middle.
        enum float pipesAbove = 10;

        enum Water : ubyte { off, warning, on }

        Water water;
        Duration waterLeft;                    /// until `water` changes
        Duration spoutLeft;                    /// until the waterfall next throws back who stands in it
        Duration flushLeft = flushFirst;       /// until the pipes flush next
        ubyte flushes = flushCount;            /// how often they will
        enum Duration flushFirst = 5.seconds, flushEvery = 3.seconds, warningTime = 5.seconds, waterTime = 30.seconds,
            spoutEvery = 1500.msecs;
        enum ubyte flushCount = 2;
        enum uint triggerPipeGold = 5347, triggerPipeGreen = 5348;
    }

    override void transferState(ref BattlegroundState state)
    {
        super.transferState(state);
        state.transfer(water, waterLeft, spoutLeft, flushLeft, flushes);
    }

    override void started(Battleground copy)
    {
        super.started(copy);
        waterLeft = dry;
        pour(copy, Water.off);
    }

    override void tick(Battleground copy, Duration elapsed)
    {
        super.tick(copy, elapsed);
        if (copy.status != BattlegroundStatus.inProgress)
            return;
        if (flushes && (flushLeft -= elapsed) <= Duration.zero)
        {
            --flushes;
            flushLeft += flushEvery;
            spout(copy, spellFlush, Yes.pipes);
        }
        if (water == Water.on && (spoutLeft -= elapsed) <= Duration.zero)
        {
            spoutLeft += spoutEvery;
            spout(copy, spellWaterSpout, No.pipes);
        }
        if ((waterLeft -= elapsed) > Duration.zero)
            return;
        final switch (water)
        {
            case Water.off:
                waterLeft = warningTime;
                return pour(copy, Water.warning);
            case Water.warning:
                waterLeft = waterTime;
                spoutLeft = spoutEvery;
                return pour(copy, Water.on);
            case Water.on:
                waterLeft = dry;
                return pour(copy, Water.off);
        }
    }

    /// Someone back in a pipe after the flushes: they come again.
    override bool areaTrigger(Battleground copy, ulong who, uint trigger)
    {
        if (trigger != triggerPipeGold && trigger != triggerPipeGreen)
            return super.areaTrigger(copy, who, trigger);
        if (copy.status == BattlegroundStatus.inProgress && !flushes)
            flushes = flushCount;
        return true;
    }

private:
    /// How long the floor stays dry: half a minute to a minute.
    static Duration dry()
    {
        import std.random : uniform;

        return uniform!"[]"(30_000, 60_000).msecs;
    }

    /// The waterfall as `to` has it: seen from the warning on, a wall to sight once it is on.
    void pour(Battleground copy, Water to)
    {
        water = to;
        copy.refit(null, (GameObject go) {
            if (go.spawn.entry != goWaterfall && go.spawn.entry != goWaterfallWall)
                return false;
            go.setDoorOpen(open: go.spawn.entry == goWaterfall ? to == Water.off : to != Water.on);
            return true;
        });
    }

    /// The pipes' spouts flush, or the waterfall's throws back whoever stands in it.
    void spout(Battleground copy, uint spell, Flag!"pipes" pipes)
    {
        import std.math : sqrt;

        enum float pipeReach = 40, waterReach = 5; // (the two spells' radii)
        Creature[] spouts;
        copy.refit((Creature c) {
            if (c.template_.entry == npcWaterSpout && (c.position.z > pipesAbove) == (pipes == Yes.pipes))
                spouts ~= c;
            return false;
        });
        foreach (c; spouts)
        {
            const spot = c.position;
            copy.castFrom(c, spell); // (what is seen of it)
            copy.throwPlayers((Position at, out Position from, out float speed, out float vertical) {
                const distance = sqrt(at.distanceSq(spot));
                if (distance > (pipes ? pipeReach : waterReach))
                    return false;
                // Out of a pipe along its length, harder the nearer its end; off the waterfall as 58873 has it.
                from = pipes ? Position(spot.x, at.y, at.z, 0) : spot;
                speed = pipes ? 20 + (pipeReach - distance) : 20;
                vertical = pipes ? 8 : 3.5f;
                return true;
            });
        }
    }
}

/// Map 618. See the module documentation.
final class RingRules : ArenaRules
{
    private
    {
        static immutable uint[2] lifts = [194_582, 194_586];
        static immutable uint[4] fires = [192_387, 192_388, 192_704, 192_705];
        /// The axe and lightning pillars with their gears, up first; the other two with their pulleys, down.
        static immutable uint[4] firstPair = [194_583, 194_585, 192_393, 192_394];
        static immutable uint[4] secondPair = [194_584, 194_587, 192_389, 192_390]; /// ditto
        /// What stops sight and steps at each raised pillar: the first pair's, the second's.
        static immutable uint[2] firstWalls = [194_580, 194_581], secondWalls = [194_578, 194_579];

        /// The lifts' way up (`TransportAnimation.dbc`: their pause); then the fire for five seconds, then the pillars.
        enum Duration liftTime = 20_133.msecs, fireTime = 5.seconds, firstTurn = 20.seconds, turnEvery = 25.seconds;

        enum Stage : ubyte { rising, burning, fighting }

        Stage stage;
        Duration left = liftTime;
        bool turned; /// the second pair is up
    }

    override void transferState(ref BattlegroundState state)
    {
        super.transferState(state);
        state.transfer(stage, left, turned);
    }

    override void started(Battleground copy)
    {
        super.started(copy);
        ulong[] found;
        copy.refit(null, (GameObject go) {
            if (go.spawn.entry == lifts[0] || go.spawn.entry == lifts[1])
                found ~= go.guid;
            return false;
        });
        foreach (lift; found)
            copy.sail(lift);
    }

    override void tick(Battleground copy, Duration elapsed)
    {
        super.tick(copy, elapsed);
        if (copy.status != BattlegroundStatus.inProgress || (left -= elapsed) > Duration.zero)
            return;
        final switch (stage)
        {
            case Stage.rising:
                stage = Stage.burning;
                left += fireTime;
                return set(copy, fires, Yes.active);
            case Stage.burning:
                stage = Stage.fighting;
                left += firstTurn;
                return set(copy, fires, No.active);
            case Stage.fighting:
                left += turnEvery;
                turned = !turned;
                set(copy, firstPair, turned ? No.active : Yes.active);
                set(copy, secondPair, turned ? Yes.active : No.active);
                // (a wall is there while its door is shut)
                set(copy, firstWalls, turned ? Yes.active : No.active);
                return set(copy, secondWalls, turned ? No.active : Yes.active);
        }
    }

private:
    void set(Battleground copy, const(uint)[] entries, Flag!"active" active)
    {
        import std.algorithm.searching : canFind;

        copy.refit(null, (GameObject go) {
            if (!entries.canFind(go.spawn.entry))
                return false;
            go.setDoorOpen(open: active == Yes.active);
            return true;
        });
    }
}
