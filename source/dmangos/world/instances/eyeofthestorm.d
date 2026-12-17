/**
 * The Eye of the Storm's rules (2.4.3 and 3.3.5a): four towers and a flag.
 *
 * A tower is taken by standing at it: each capture point's bar (0 the Horde's end, 100 the Alliance's, 50 at the
 * start) moves towards the side with more living players within its radius, faster the more they outnumber the
 * others; past the neutral band (the middle 40) the tower is that side's, back inside it nobody's. The point's game
 * object gives the radius (80 yards), the band, the superiority that counts (1 to 5) and the times for the whole
 * bar (180 seconds at the least, 90 at the most); how the bar moves between those is our reading of them. Each side's
 * resources grow every two seconds by 1, 2, 5 or 10 for one to four towers held; 2,000 win (1,600 from patch 3.2.0,
 * Warcraft Wiki "Patch 3.2.0"). The flag stands in the middle: its carrier (aura 34976) scores 75, 85, 100 or 500
 * for one to four towers held by bringing it to a tower its side holds (Warcraft Wiki "Eye of the Storm"; patch
 * 2.2.0). A carrier who dies or leaves drops it; left alone for ten seconds it goes back to the middle, as it does
 * ten seconds after a capture. Each 260 resources (160 on the holiday) give the side a bonus honor unit; at the end
 * the winner one more, and both a unit for the map (the cores' estimate: CMaNGOS-tbc `BattleGroundEY`, as the tick,
 * the delays and the honor intervals).
 *
 * The map's battleground events: a tower's (0 the Fel Reaver Ruins, 1 the Blood Elf Tower, 2 the Draenei Ruins,
 * 3 the Mage Tower) banners and spirit guide (event2: 0 the Alliance's, 1 the Horde's, 2 nobody's); the flag
 * (event 4: 4 in the middle, a tower's number where it was just brought); the doors.
 */
module dmangos.world.instances.eyeofthestorm;

import std.typecons : Flag, No, Yes;

import core.time : Duration, msecs, seconds;

import dmangos.world.instances.battleground;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.session.opcodes : ChatType;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.battleground : PlayerPositions;
import dmangos.world.character : Character;
import dmangos.world.instances.battlegroundstate : BattlegroundState;

/// The towers, in the order of their events.
enum size_t towerCount = 4;

/// Victory (2,000; 3.3.5a 1,600).
enum uint maxResources = isWotlk ? 1600 : 2000;

/// The resources' tick, and its points for one to four towers.
enum Duration tickInterval = 2.seconds;
/// ditto
immutable uint[towerCount] tickPoints = [1, 2, 5, 10];
/// A flag's points, for one to four towers.
immutable uint[towerCount] flagPoints = [75, 85, 100, 500];
/// Resources for each bonus honor unit (and on the holiday weekend).
enum uint honorInterval = 260, weekendHonorInterval = 160;

/// The capture point game objects' values (type 29: `data0`, `data12` to `data17`).
enum float captureRadius = 80;
/// ditto
enum float neutralBand = 40;
/// ditto
enum int minSuperiority = 1, maxSuperiority = 5;
/// ditto
enum float slowestSeconds = 180, fastestSeconds = 90;

/// The capture points (TrinityCore 3.3.5's positions of the points' objects).
immutable float[3][towerCount] capturePoints = [[2024.60, 1742.82, 1195.16], [2050.49, 1372.24, 1194.56],
    [2301.01, 1386.93, 1197.18], [2282.12, 1760.01, 1189.71]];

/// Each tower's graveyard (`WorldSafeLocs.dbc`), and the sides' main ones.
immutable uint[towerCount] towerGraveyards = [1105, 1106, 1107, 1108];
/// ditto
immutable uint[2] mainGraveyards = [1103, 1104];

/// The area triggers at the towers where a flag is brought (two each).
immutable uint[2][towerCount] towerTriggers = [[4514, 4515], [4476, 4512], [4518, 4519], [4516, 4517]];

/// World states: the resources, the towers held, each tower's owner (nobody, the Alliance, the Horde).
immutable uint[2] resourceStates = [2749, 2750], towerCountStates = [2752, 2753];
/// ditto
immutable uint[3][towerCount] towerStates = [[2725, 2726, 2727], [2722, 2723, 2724], [2731, 2732, 2733],
    [2728, 2730, 2729]];
/// ditto: the flag in the middle; each side's flag icon (1 none, 2 its player carries it)
enum uint stateFlagReady = 2757;
/// ditto
immutable uint[2] flagStates = [2769, 2770];
/// ditto: a player's capture bar (shown, its value, the neutral band)
enum uint stateBarShown = 2718, stateBarValue = 2719, stateBarBand = 2720;

/// The flag: the middle's, the dropped one, the carrier's aura, the dropper's (no taking it up again at once).
enum uint goFlag = 184141, goFlagDropped = 184142, spellFlag = 34976, spellRecentlyDropped = 42792;
/// The flag's event, and its middle.
enum ubyte eventFlag = 4, flagMiddle = 4;
/// Until a dropped flag, or one brought to a tower, is back in the middle.
enum Duration flagReturnTime = 10.seconds;

/// The flag's whereabouts.
enum FlagState : ubyte
{
    middle,
    carried,
    dropped,
    returning,
}

/// `mangos_string`: a tower taken, by tower and side (lost: 8 later); the flag's.
immutable uint[2][towerCount] stringTaken = [[673, 674], [671, 672], [669, 670], [667, 668]];
/// ditto
enum uint stringLostOffset = 8, stringFlagTaken = 683, stringFlagDropped = 686, stringFlagReset = 687;
/// ditto
immutable uint[2] stringCaptured = [684, 685];

/// Sounds: the flag taken, brought, reset (by the side that took or brought it).
immutable uint[2] soundTaken = [8212, 8174], soundCaptured = [8173, 8213];
/// ditto
enum uint soundReset = 8192;

/// The scoreboard's own column.
enum size_t scoreFlags = 0;

/// The chat type of a side's messages.
private ChatType sideChat(size_t side) pure nothrow @nogc @safe
{
    return side == 0 ? ChatType.CHAT_MSG_BG_SYSTEM_ALLIANCE : ChatType.CHAT_MSG_BG_SYSTEM_HORDE;
}

/**
 * The bar of a capture point, `bar` (0 to 100), after `seconds` with `alliance` and `horde` players at it: it moves
 * towards the side with more, by 100 over the whole bar's time, which falls from 180 seconds at a superiority of 1 to
 * 90 at 5 or more.
 */
float moveBar(float bar, uint alliance, uint horde, float seconds) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : clamp;

    const diff = cast(int) alliance - cast(int) horde;
    if (diff == 0)
        return bar;
    const superiority = clamp(diff < 0 ? -diff : diff, minSuperiority, maxSuperiority);
    const whole = slowestSeconds - (slowestSeconds - fastestSeconds) * (superiority - minSuperiority)
        / (maxSuperiority - minSuperiority);
    const step = 100.0f / whole * seconds;
    return clamp(bar + (diff > 0 ? step : -step), 0.0f, 100.0f);
}

/// Whose a bar of `bar` makes its tower: 0 the Alliance, 1 the Horde, 2 nobody.
ubyte barOwner(float bar) pure nothrow @nogc @safe
{
    if (bar >= 50 + neutralBand / 2)
        return 0;
    if (bar <= 50 - neutralBand / 2)
        return 1;
    return 2;
}

/// See the module documentation.
final class EyeRules : BattlegroundRules
{
    ubyte[towerCount] owner = [2, 2, 2, 2]; /// each tower's (2 nobody)
    float[towerCount] bar = [50, 50, 50, 50];
    Duration sinceTick;
    uint[2] towardsHonor;
    FlagState flag;
    ulong carrier;
    ulong dropped;         /// the dropped flag's object
    Duration flagLeft;     /// until it is back in the middle
    private ubyte[ulong] barShown; /// the tower whose bar a player sees (its number + 1)

    override void transferState(ref BattlegroundState state)
    {
        state.transfer(owner, bar, sinceTick, towardsHonor, flag, carrier, dropped, flagLeft);
    }

    override void reset(Battleground copy)
    {
        foreach (side; 0 .. 2)
        {
            copy.setWorldState(resourceStates[side], 0);
            copy.setWorldState(towerCountStates[side], 0);
            copy.setWorldState(flagStates[side], 1);
            copy.graveyardTeams[mainGraveyards[side]] = side == 0 ? teamAllianceLink : teamHordeLink;
        }
        copy.setWorldState(stateFlagReady, 0);
        foreach (ubyte n; 0 .. towerCount)
        {
            foreach (k; 0 .. 3)
                copy.setWorldState(towerStates[n][k], k == 2);
            copy.graveyardTeams[towerGraveyards[n]] = teamInvalidLink;
            copy.spawnEvent(n, 2, Yes.spawn);
        }
    }

    override void started(Battleground copy)
    {
        flag = FlagState.middle;
        copy.spawnEvent(eventFlag, flagMiddle, Yes.spawn);
        copy.setWorldState(stateFlagReady, 1);
    }

    override void tick(Battleground copy, Duration elapsed)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        if (copy.status != BattlegroundStatus.inProgress)
            return;
        towers(copy, elapsed);
        static if (isWotlk)
        {
            import dmangos.world.instances.honorabledefender : keepHonorableDefenders;

            keepHonorableDefenders(copy, capturePoints[], owner[]);
        }
        if ((flag == FlagState.dropped || flag == FlagState.returning) && flagLeft > Duration.zero)
        {
            flagLeft -= elapsed;
            if (flagLeft <= Duration.zero)
                flagBack(copy, flag == FlagState.dropped);
        }
        sinceTick += elapsed;
        if (sinceTick < tickInterval)
            return;
        sinceTick -= tickInterval;
        foreach (ubyte side; 0 .. 2)
            if (const held = heldBy(side))
                gain(copy, side, tickPoints[held - 1]);
    }

    override bool objectUsed(Battleground copy, ulong who, GameObject go)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        const entry = go.spawn.entry;
        if (entry != goFlag && entry != goFlagDropped)
            return false;
        auto m = who in copy.members;
        if (m is null || copy.status != BattlegroundStatus.inProgress || !copy.memberAlive(who))
            return true;
        if (entry == goFlag ? flag != FlagState.middle : flag != FlagState.dropped)
            return true;
        if (entry == goFlagDropped)
        {
            auto c = cast(Character) copy.memberSession(who);
            if (c !is null && c.state !is null && c.state.auras.find(spellRecentlyDropped) !is null)
                return true;
            removeDropped(copy);
        }
        else
            copy.spawnEvent(eventFlag, flagMiddle, No.spawn);
        flag = FlagState.carried;
        carrier = who;
        copy.setWorldState(stateFlagReady, 0);
        copy.setWorldState(flagStates[m.team], 2);
        copy.castOn(who, spellFlag);
        copy.playSound(soundTaken[m.team]);
        copy.message(stringFlagTaken, sideChat(m.team), who, [m.identity.name]);
        return true;
    }

    override void playerKilled(Battleground copy, ulong victim, ulong killer)
    {
        dropFlagOf(copy, victim);
    }

    override void playerLeaving(Battleground copy, ulong guid)
    {
        static if (isWotlk)
        {
            import dmangos.world.instances.honorabledefender : dropHonorableDefenders;

            dropHonorableDefenders(copy, guid);
        }
        dropFlagOf(copy, guid);
        barShown.remove(guid);
    }

    override void auraLost(Battleground copy, ulong who, uint spell)
    {
        if (spell == spellFlag && who == carrier)
            dropFlagOf(copy, who);
    }

    override void playerRestored(Battleground copy, ulong guid)
    {
        if (carrier != guid)
            copy.removeAuraOf(guid, spellFlag);
        else if (!copy.memberAlive(guid))
            dropFlagOf(copy, guid);
        else if (auto c = cast(Character) copy.memberSession(guid))
            if (c.state !is null && c.state.auras.find(spellFlag) is null)
                copy.castOn(guid, spellFlag);
    }

    /// A tower's trigger: its side's carrier scores there.
    override bool areaTrigger(Battleground copy, ulong who, uint trigger)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        foreach (ubyte n; 0 .. towerCount)
            if (trigger == towerTriggers[n][0] || trigger == towerTriggers[n][1])
            {
                auto m = who in copy.members;
                if (m !is null && copy.status == BattlegroundStatus.inProgress && carrier == who
                    && flag == FlagState.carried && owner[n] == m.team && copy.memberAlive(who))
                    capture(copy, who, m.team, n);
                return true;
            }
        return false;
    }

    override Winner prematureWinner(Battleground copy)
    {
        const a = copy.worldStates.get(resourceStates[0], 0), h = copy.worldStates.get(resourceStates[1], 0);
        return a > h ? Winner.alliance : h > a ? Winner.horde : Winner.none;
    }

    override void ending(Battleground copy, Winner winner)
    {
        static if (isWotlk)
        {
            import dmangos.world.instances.honorabledefender : dropHonorableDefenders;

            dropHonorableDefenders(copy);
        }
        if (winner == Winner.alliance)
            copy.rewardHonorToTeam(1, Side.alliance);
        else if (winner == Winner.horde)
            copy.rewardHonorToTeam(1, Side.horde);
        foreach (ubyte side; 0 .. 2)
            copy.rewardHonorToTeam(1, sideOf(side));
        foreach (guid, _; barShown)
            if (auto who = copy.memberSession(guid))
                who.deliver(imported!"dmangos.protocol.worldstate".updateWorldState(stateBarShown, 0));
        barShown = null;
    }

    /// The carrier's flag, as `playerPositions` shows it to both sides.
    override PlayerPositions playerPositions(Battleground copy, Side team)
    {
        import dmangos.protocol.battleground : PositionMark;

        typeof(return) shown;
        foreach (guid, ref m; copy.members)
            if (m.team == team)
                if (auto who = copy.onlinePlayerOf(guid))
                    shown.team ~= PositionMark(guid, who.state.position.x, who.state.position.y);
        auto held = carrier && flag == FlagState.carried ? copy.onlinePlayerOf(carrier) : null;
        if (held !is null)
            shown.carriers ~= PositionMark(carrier, held.state.position.x, held.state.position.y);
        return shown;
    }

    override uint scoreOf(Battleground copy, ubyte side)
    {
        return copy.worldStates.get(resourceStates[side], 0);
    }

    static if (isWotlk)
        override bool achievementHolds(Battleground copy, uint criterion, ulong player)
        {
            // "Eye of the Storm Domination" and "Storm Glory": all four towers.
            const m = player in copy.members;
            return m !is null && (criterion == 1239 || criterion == 3693) && heldBy(cast(ubyte) m.team) == owner.length;
        }

private:
    uint heldBy(ubyte side) const
    {
        uint held;
        foreach (o; owner)
            held += o == side;
        return held;
    }

    /// `points` resources to `side`, its honor with them; the end at the most.
    void gain(Battleground copy, ubyte side, uint points)
    {
        uint value = copy.worldStates.get(resourceStates[side], 0) + points;
        if (value > maxResources)
            value = maxResources;
        copy.setWorldState(resourceStates[side], value);
        towardsHonor[side] += points;
        const every = copy.weekend ? weekendHonorInterval : honorInterval;
        while (towardsHonor[side] >= every)
        {
            copy.rewardHonorToTeam(1, sideOf(side));
            towardsHonor[side] -= every;
        }
        if (value >= maxResources)
            copy.end(Battleground.winnerOf(sideOf(side)));
    }

    /// The bars, by who stands at each point; a tower changing hands.
    void towers(Battleground copy, Duration elapsed)
    {
        import dmangos.protocol.worldstate : updateWorldState;

        uint[2][towerCount] at;
        ubyte[ulong] near;
        foreach (guid, ref m; copy.members)
        {
            auto who = copy.memberSession(guid);
            if (who is null || !copy.memberAlive(guid))
                continue;
            const p = who.state.position;
            foreach (ubyte n; 0 .. towerCount)
            {
                const dx = p.x - capturePoints[n][0], dy = p.y - capturePoints[n][1], dz = p.z - capturePoints[n][2];
                if (dx * dx + dy * dy + dz * dz <= captureRadius * captureRadius)
                {
                    ++at[n][m.team];
                    near[guid] = cast(ubyte)(n + 1);
                    break;
                }
            }
        }
        const seconds = elapsed.total!"msecs" / 1000.0f;
        foreach (ubyte n; 0 .. towerCount)
        {
            bar[n] = moveBar(bar[n], at[n][0], at[n][1], seconds);
            const now = barOwner(bar[n]);
            if (owner[n] != 2 && now != owner[n])
                lose(copy, n);
            if (owner[n] == 2 && now != 2)
                take(copy, n, now);
        }
        // The bars of those at a point, and gone for those who left one.
        foreach (guid, n; near)
            if (auto who = copy.memberSession(guid))
            {
                if (barShown.get(guid, 0) != n)
                {
                    who.deliver(updateWorldState(stateBarShown, 1));
                    who.deliver(updateWorldState(stateBarBand, cast(uint) neutralBand));
                }
                who.deliver(updateWorldState(stateBarValue, cast(uint) bar[n - 1]));
            }
        foreach (guid, _; barShown)
            if (guid !in near)
                if (auto who = copy.memberSession(guid))
                    who.deliver(updateWorldState(stateBarShown, 0));
        barShown = near;
    }

    void take(Battleground copy, ubyte n, ubyte side)
    {
        owner[n] = side;
        setTowerStates(copy, n);
        copy.graveyardTeams[towerGraveyards[n]] = side == 0 ? teamAllianceLink : teamHordeLink;
        copy.spawnEvent(n, side, Yes.spawn);
        copy.message(stringTaken[n][side], sideChat(side));
        copy.playSound(soundCaptured[side]);
    }

    void lose(Battleground copy, ubyte n)
    {
        const side = owner[n];
        owner[n] = 2;
        setTowerStates(copy, n);
        copy.graveyardTeams[towerGraveyards[n]] = teamInvalidLink;
        copy.spawnEvent(n, 2, Yes.spawn);
        copy.message(stringTaken[n][side] + stringLostOffset, sideChat(side));
    }

    void setTowerStates(Battleground copy, ubyte n)
    {
        foreach (k; 0 .. 3)
            copy.setWorldState(towerStates[n][k], (owner[n] == 2 ? 0 : owner[n] + 1) == k);
        foreach (ubyte side; 0 .. 2)
            copy.setWorldState(towerCountStates[side], heldBy(side));
    }

    /// The flag brought to tower `n`.
    void capture(Battleground copy, ulong who, Side team, ubyte n)
    {
        const side = cast(ubyte) team;
        copy.pvpActive(who);
        carrier = 0;
        copy.removeAuraOf(who, spellFlag);
        copy.setWorldState(flagStates[side], 1);
        copy.addScore(who, scoreFlags);
        copy.playSound(soundCaptured[side]);
        copy.message(stringCaptured[side], sideChat(side), who);
        flag = FlagState.returning;
        flagLeft = flagReturnTime;
        copy.spawnEvent(eventFlag, n, Yes.spawn);
        if (const held = heldBy(side))
            gain(copy, side, flagPoints[held - 1]);
    }

    /// The flag `who` carries falls where it is.
    void dropFlagOf(Battleground copy, ulong who)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        if (who == 0 || who != carrier || flag != FlagState.carried)
            return;
        carrier = 0;
        copy.removeAuraOf(who, spellFlag);
        foreach (side; 0 .. 2)
            copy.setWorldState(flagStates[side], 1);
        if (copy.status != BattlegroundStatus.inProgress)
            return;
        flag = FlagState.dropped;
        flagLeft = flagReturnTime;
        dropped = copy.placeObjectAt(who, goFlagDropped);
        if (dropped == 0) // nowhere to put it (its carrier is not here): back in the middle
            return flagBack(copy, said: false);
        copy.castOn(who, spellRecentlyDropped);
        copy.message(stringFlagDropped, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
    }

    /// The flag in the middle again (`said`: "the flag has been reset").
    void flagBack(Battleground copy, bool said)
    {
        removeDropped(copy);
        flag = FlagState.middle;
        flagLeft = Duration.zero;
        copy.spawnEvent(eventFlag, flagMiddle, Yes.spawn);
        copy.setWorldState(stateFlagReady, 1);
        if (said)
        {
            copy.message(stringFlagReset, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
            copy.playSound(soundReset);
        }
    }

    void removeDropped(Battleground copy)
    {
        if (dropped)
            copy.removeObject(dropped);
        dropped = 0;
    }
}

unittest
{
    // One player alone takes a neutral tower in 36 seconds (20 of the bar's 100, at 180 seconds for all of it),
    // five or more in 18.
    float b = 50;
    foreach (_; 0 .. 18)
        b = moveBar(b, 1, 0, 2.01);
    assert(barOwner(b) == 0 && barOwner(moveBar(50, 1, 0, 35)) == 2);
    assert(barOwner(moveBar(50, 0, 7, 18.1)) == 1 && barOwner(moveBar(50, 0, 7, 17)) == 2);
    assert(moveBar(50, 3, 3, 100) == 50, "even numbers hold it");
    assert(moveBar(99, 5, 0, 10) == 100);
}
