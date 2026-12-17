/**
 * 2.4.3's arena matches: Nagrand Arena, Blade's Edge Arena, the Ruins of Lordaeron. A match is two sides, gold (the
 * copy's first side) and green, of any faction and any realm of the battlegroup, made by the queue
 * (`BattlegroundQueue.updateArena`). Its countdown is a minute (701 to 704 say it), its players under Arena
 * Preparation (32727) until the doors open; a side with nobody alive left loses (CMaNGOS-tbc
 * `CheckArenaWinConditions`). No honor, no marks.
 *
 * A rated match moves both teams' ratings (`dmangos.world.social.arenateam`: Elo, K = 32) and those of the players
 * who fought, or left before it ended: the copy writes each team's result into its own realm's database
 * (`ArenaResultRecord`), and that realm applies it to the team (`dmangos.world.social.arenaresults`), so a team is
 * only ever changed on its own realm.
 */
module dmangos.world.instances.arena;

import std.typecons : Flag, No, Yes;

import core.time : Duration, MonoTime;

import dmangos.world.instances.battleground : Battleground, BattlegroundRules, Side, Winner;
import dmangos.world.instances.bgqueue : BattlegroundQueue, BattlegroundStatus;
import dmangos.protocol.battleground : ArenaScoreHeader;
import dmangos.clientversion : isWotlk;

/// `Arena Preparation`: until the doors open.
enum uint spellArenaPreparation = 32727;

/// The battleground event of the Shadow Sight orbs (the arena maps' spawns of 184663 and 184664), and when they come.
enum ubyte eventShadowSight = 253;
/// ditto: 90 s after the doors open (warcraft.wiki.gg, the audit's source; the event number is the cores' data)
enum shadowSightAfter = imported!"core.time".seconds(90);

/// `mangos_string`: "One minute", "Thirty seconds", "Fifteen seconds until the Arena battle begins!", "has begun!"
enum uint arenaOneMinute = 701, arenaThirtySeconds = 702, arenaFifteenSeconds = 703, arenaBegun = 704;

/// See the module documentation.
class ArenaRules : BattlegroundRules
{
    import dmangos.world.instances.battlegroundstate : BattlegroundState;

    /// The match as the queue made it (asked for when the copy is made).
    BattlegroundQueue.ArenaMatch match;
    /// Each side's team's name (for the scoreboard), and its rating's change once over.
    string[2] names;
    /// ditto
    int[2] changes;
    /// Rated: players who left before the end, by side (each loses as its side would have).
    ulong[][2] deserted;
    /// How long the doors have been open, until the Shadow Sight orbs come.
    Duration sinceStart;

    override void transferState(ref BattlegroundState state)
    {
        state.transfer(match.arenaType, match.rated, match.teams, match.ratings, match.realms, names, changes, deserted,
            sinceStart);
    }

    /// The doors open: Arena Preparation off; 3.3.5a: buffs about to end too.
    override void started(Battleground copy)
    {
        foreach (guid, ref m; copy.members)
        {
            copy.removeAuraOf(guid, spellArenaPreparation);
            if (auto c = copy.participant(guid)) // (patch 2.2.0: armor stays as it is now)
                c.battlegroundArenaMatch(on: true);
            static if (isWotlk)
                if (auto c = copy.participant(guid))
                    c.battlegroundArenaStarts();
        }
    }

    /// Arriving before the doors open: Arena Preparation, and every cooldown of 15 minutes or less over (warcraft.wiki
    /// "Arena"; CMaNGOS-tbc `RemoveArenaSpellCooldowns`).
    override void playerArrived(Battleground copy, ulong guid)
    {
        if (copy.status != BattlegroundStatus.waitJoin)
            return;
        copy.castOn(guid, spellArenaPreparation);
        copy.resetCooldownsOf(guid);
    }

    override void tick(Battleground copy, Duration elapsed)
    {
        if (copy.status == BattlegroundStatus.inProgress && sinceStart < shadowSightAfter)
        {
            sinceStart += elapsed;
            if (sinceStart >= shadowSightAfter)
                copy.spawnEvent(eventShadowSight, 0, Yes.spawn);
        }
        const w = winnerNow(copy);
        if (w != Winner.none || bothGone(copy))
            copy.end(w);
    }

    /// A rated match's player leaving while it is on loses with its side.
    override void playerLeaving(Battleground copy, ulong guid)
    {
        if (auto c = copy.participant(guid))
            c.battlegroundArenaMatch(on: false);
        if (match.rated && copy.status == BattlegroundStatus.inProgress)
            if (auto m = guid in copy.members)
                deserted[m.team] ~= guid;
    }

    /// The side left with nobody alive loses, while the other has someone.
    private Winner winnerNow(Battleground copy)
    {
        uint[2] alive, present;
        foreach (guid, ref m; copy.members)
        {
            ++present[m.team];
            if (m.offlineSince == MonoTime.init && copy.memberAlive(guid))
                ++alive[m.team];
        }
        if (!alive[Side.alliance] && present[Side.horde] && alive[Side.horde])
            return Winner.horde;
        if (!alive[Side.horde] && present[Side.alliance] && alive[Side.alliance])
            return Winner.alliance;
        return Winner.none;
    }

    private static bool bothGone(Battleground copy)
    {
        foreach (guid, ref m; copy.members)
            if (m.offlineSince == MonoTime.init && copy.memberAlive(guid))
                return false;
        return true;
    }

    /// Over: a rated match's ratings move, each team's result written to its realm.
    override void ending(Battleground copy, Winner winner)
    {
        import dmangos.world.social.arenateam : ratingLost, ratingWon;

        foreach (guid, ref m; copy.members)
            if (auto c = copy.participant(guid))
                c.battlegroundArenaMatch(on: false);
        if (!match.rated || winner == Winner.none)
            return;
        const w = winner == Winner.alliance ? Side.alliance : Side.horde;
        const l = w == Side.alliance ? Side.horde : Side.alliance;
        changes[w] = ratingWon(match.ratings[w], match.ratings[l]);
        changes[l] = ratingLost(match.ratings[l], match.ratings[w]);
        foreach (Side side; [Side.alliance, Side.horde])
            copy.publishArenaResult(side, side == w, changes[side], match.ratings[side == w ? l : w],
                participants(copy, side));
        static if (isWotlk) // the winners' achievements: TrinityCore's `WIN_ARENA`, by the arena's map, `WIN_RATED_ARENA`
        {
            import dmangos.world.character : Character;
            import dmangos.world.character.achievements : AchievementMark, CountedOn, CriteriaType;
            import dmangos.world.combat.unit : UnitRef;

            foreach (guid, ref m; copy.members)
                if (m.team == w)
                    if (auto who = cast(Character) copy.participant(guid))
                    {
                        who.state.countAchievement(CriteriaType.winArena, copy.mapId);
                        // (`WIN_RATED_ARENA`'s value: the team's rating; TrinityCore's, the player's own)
                        who.state.countAchievement(CriteriaType.winRatedArena, 0, 1, CountedOn(UnitRef.init,
                            match.ratings[w] ? match.ratings[w] : 1));
                    }
            foreach (guid, ref m; copy.members)
                if (m.team == l)
                    if (auto who = cast(Character) copy.participant(guid)) // (a row of wins ends)
                        who.state.markAchievement(AchievementMark.arenaLost);
        }
    }

    /// The players of `side` who fought: those still in it, and those who left it.
    private uint[] participants(Battleground copy, Side side)
    {
        uint[] players;
        foreach (guid, ref m; copy.members)
            if (m.team == side)
                players ~= cast(uint) guid;
        foreach (guid; deserted[side])
            players ~= cast(uint) guid;
        return players;
    }

    /// The scoreboard's arena part: each side's team's name, its rating before and after.
    ArenaScoreHeader scoreHeader() const
    {
        import dmangos.world.social.arenateam : movedRating;

        typeof(return) h;
        foreach (i; 0 .. 2)
        {
            h.names[i] = names[i];
            h.oldRatings[i] = match.ratings[i];
            h.newRatings[i] = movedRating(match.ratings[i], changes[i]);
        }
        return h;
    }
}
