/**
 * What a battleground asks of the players in it and of the realms they come from, and nothing more: a participant's
 * actions (its marks, honor, reputation, quest credit, a spell cast on it, leaving), and the realms' result
 * publication addressed by realm id. `Character` is a participant; a battlegroup's realms, or the one realm, publish.
 * The battleground finds its participants through its own lookup (`Battleground.participant`), which keeps its rules:
 * only members of the copy, by their realm-qualified GUIDs.
 */
module dmangos.world.instances.participant;

import dmangos.world.data.database : BattlegroundReward, PvpStatsBattleground, PvpStatsPlayer;
import dmangos.world.objects.movement : Position;
import std.typecons : Flag;

/// A player in a battleground, as the match acts on it. Each does nothing if the player is not in the world.
interface BattlegroundParticipant
{
    /// Whether it has an aura of `spell` (Inactive, Idle).
    bool battlegroundHasAura(uint spell);

    /// The battle on `map` ended, `won` or not: alive again, its marks (`markSpell`; 0: paid with the published
    /// result); the losers had `losingScore`.
    void battlegroundEnded(uint markSpell, uint map, bool won, uint losingScore);

    /// Bonus honor; whether it counted.
    bool battlegroundBonusHonor(uint honor);

    /// 3.3.5a: a Random Battleground's or Call to Arms win: whether its first of the day (`arenaPoints` paid then).
    bool battlegroundFirstBonusWin(uint arenaPoints);

    /// Reputation with `faction`.
    void battlegroundReputation(uint faction, int amount);

    /// A spell the battleground casts on it (a quest's credit, an arena's preparation).
    void battlegroundCast(uint spell);

    /// 2.4.3: its arena match on (`on`) or over: no armor changed while it is on.
    void battlegroundArenaMatch(bool on);

    /// `spell`'s auras held while the battleground wants them (`Battlefield.holdAuraHere`).
    void battlegroundHoldAura(uint spell);

    /// Kill credit `entry` toward its quests (an objective taken).
    void battlegroundKillCredit(uint entry);

    /// An aura taken off (a flag it no longer carries).
    void battlegroundRemoveAura(uint spell);

    /// 2.4.3's arena entry: its cooldowns of 15 minutes or less are over.
    void battlegroundResetCooldowns();

    /// 3.3.5a's arena start: short buffs go, and rage and runic power (`Battlefield.arenaStartsHere`).
    void battlegroundArenaStarts();

    /// Out of the copy, back where it came from if `teleport`.
    void battlegroundLeave(Flag!"teleport" teleport);

    /// Elsewhere on the battle's map (a portal, a new round: `fresh`: alive, whole and out of combat).
    void battlegroundMove(uint map, Position at, Flag!"fresh" fresh);

    /// Thrown from a point, `speed` yards a second along and `vertical` up (a pipe's flush).
    void battlegroundThrow(Position from, float speed, float vertical);

    /// The spirit guides' pulse brought it back.
    void battlegroundSpiritHealed();

    /// It died: its insignia may be taken from its body.
    void battlegroundMarkInsignia();

    /// It acted on an objective: what ends with that ends (Stealth, Divine Shield, Ice Block and the like).
    void battlegroundPvpActive();

    /// Its honor rank, as the scoreboard shows it.
    @property uint visibleHonorRank();
}

/// Where a battleground's results go: each player's own realm, by realm id.
interface BattlegroundResults
{
    /// Whether realm `realm` keeps the scoreboard (`battleground_score_statistics`); false for a realm not here.
    bool keepsScores(uint realm);

    /// The match's result for realm `realm`'s players (`WorldDatabase.publishBattlegroundResult`): its rows, written
    /// once; false if not written (or no such realm).
    bool publishResult(uint realm, uint hostRealm, uint match, const PvpStatsBattleground result,
        const(PvpStatsPlayer)[] scores, const(BattlegroundReward)[] rewards, bool keepStatistics);

    /// The scoreboard of realm `realm`'s players kept (`WorldDatabase.savePvpStats`).
    void savePvpStats(uint realm, const PvpStatsBattleground result, const(PvpStatsPlayer)[] scores);
}
