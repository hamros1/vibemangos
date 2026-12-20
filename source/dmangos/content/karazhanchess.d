/// Karazhan's chess event (the Gamesman's Hall): the Echo of Medivh's game, its sixteen pieces a side, the board, the
/// victory and the cheats.
///
/// Facts from CMaNGOS-tbc's `chess_event.cpp` and `instance_karazhan`'s chess part (the pieces' abilities, ranges and
/// facing, the move squares, the sounds, the stalkers lit beside the board, the reset), its spell code for the chess
/// spells (`SpellEffects`: the moves, the facing, the melee actions, the cheats, Burning Flames), the world DB (the
/// board's creatures, `spell_script_target`, the gossip texts) and 2.4.3's Spell.dbc (each spell cast below is there,
/// and each line in `script_text`; the abilities' intervals are their cooldowns).
/// - The first player in decides the players' side. A player who asks a piece of that side to be controlled
///   ("Control King Llane" the first, the others once the game is on) is sent to the waiting room and controls it;
///   the game begins with the first. Its pieces then stand on their squares, each attacking the enemy before it every
///   three seconds; those nobody controls use their two abilities in turn at the enemy before them (healers at a
///   hurt friend); Medivh's pieces also turn to an enemy beside them, or one time in seven move toward the nearest
///   enemy, every five seconds.
/// - A move: the piece names a free square, the square answers (taken, the piece's moves cool down), and two
///   seconds later the piece walks there, a marker on it, and faces an enemy beside it or as it faced.
/// - A piece fallen lights a stalker beside the board in its likeness, and Medivh speaks of it; its body goes ten
///   seconds on. A king first struck by a piece: "check".
/// - A king fallen ends the game: Medivh's, a win (his words, the hall's curse lifted, the exit door open, the Dust
///   Covered Chest; thirty seconds of victory lights); the players', a loss. The pieces stop, those controlled let
///   go; 35 seconds on the board is set again. Won, a friendly game may be played (no AI moves, no cheats, no
///   chest), ended by a king or by asking Medivh to reset the board.
/// - Every 90 seconds of a game Medivh cheats: the Hand of Medivh on his pieces, or the Fury of Medivh: fires on the
///   players' pieces that burn every piece in them for a minute.
///
/// Done here, as this engine has it not (CMaNGOS: core code): the move, facing and melee action spells' answers,
/// the pieces' attack timer and the fires' periodic triggers, Burning Flames burning only pieces. Done differently:
/// a piece of Medivh turns to an enemy beside it itself (CMaNGOS: Change Facing through a square); Shadow Mend and
/// Poison Cloud are cast at their target (CMaNGOS: through their selector spells); each piece cheated on casts the
/// cheat's spell on itself (CMaNGOS: Medivh's selector spells); the victory tools light where they stand (CMaNGOS:
/// hopping between squares); the side stalkers applaud once (CMaNGOS: an emote state); the
/// players' king's option waits while the board is set again. The Chessboard keeps Game In Session on nearby players.
/// The chest bunny has no cleanup script.
module dmangos.content.karazhanchess;

import core.time : msecs, seconds;
import std.math : PI, atan2;
import dmangos.scripting;

private enum : uint
{
    echoOfMedivh = 16_816, squareWhite = 17_208, squareBlack = 17_305, sideStalker = 22_519, statusBar = 22_520,
    victoryController = 22_524, victoryTool = 22_523, furyVisual = 22_521, dustCoveredChest = 185_119,
    footman = 17_211, charger = 21_664, cleric = 21_682, conjurer = 21_683, chessElemental = 21_160, llane = 21_684,
    grunt = 17_469, wolf = 21_748, necrolyte = 21_747, warlock = 21_750, daemon = 21_726, blackhand = 21_752,
}

private enum : uint
{
    controlPiece = 30_019, inGame = 30_532, recentlyInGame = 30_529, chessMove = 30_012, moveToSquare = 30_253,
    moveCooldown = 30_543, moveMarker = 32_261, disableSquare = 32_745, squareUsed = 39_400, changeFacing = 30_284,
    faceSquare = 30_270, attackTimer = 32_226, takeAction = 32_225, meleeDamage = 32_247, gameOver = 39_401,
    clearBoard = 37_366, boardVisual = 39_390, victoryVisual = 39_395, handOfMedivh = 39_339, furyAura = 39_383,
    burningFlames = 39_384, furyOnHorde = 39_343, furyOnAlliance = 39_345,
}

/// The pieces of each side, pawn, knight, bishop, queen, rook, king.
private immutable uint[6] alliancePieces = [footman, charger, cleric, conjurer, chessElemental, llane];
private immutable uint[6] hordePieces = [grunt, wolf, necrolyte, warlock, daemon, blackhand];
private enum Kind : ubyte { pawn, knight, bishop, queen, rook, king }

/// Where the board is (the Chessboard's place), and how far it reaches.
private immutable Location board = Location(-11080.6, -1876.4, 220.7);
private enum float boardReach = 60;
private enum uint chessboard = 185_324;

enum Tag chessTaken = tag!"karazhan.chess_taken", chessBegin = tag!"karazhan.chess_begin",
    chessOver = tag!"karazhan.chess_over", chessHome = tag!"karazhan.chess_home",
    chessSound = tag!"karazhan.chess_sound", chessState = tag!"karazhan.chess_state",
    chessSide = tag!"karazhan.chess_side", chessFriendly = tag!"karazhan.chess_friendly",
    chessCheck = tag!"karazhan.chess_check", chessResetBoard = tag!"karazhan.chess_reset_board",
    chessCheat = tag!"karazhan.chess_cheat";

/// A side: 1 the Alliance, 2 the Horde; 0 for no piece.
private ubyte sideOf(uint entry)
{
    foreach (kind; alliancePieces)
        if (kind == entry)
            return 1;
    foreach (kind; hordePieces)
        if (kind == entry)
            return 2;
    return 0;
}

private Kind kindOf(uint entry)
{
    foreach (i; 0 .. 6)
        if (alliancePieces[i] == entry || hordePieces[i] == entry)
            return cast(Kind) i;
    return Kind.pawn;
}

/// One of a piece's two abilities: its spell, how far and how narrowly ahead it looks, at whom, and how soon the
/// next (its cooldown).
private struct Way
{
    uint spell;
    float range;
    bool narrow;   /// a target straight ahead (15 degrees), not the half before it
    bool aimed;    /// cast at the target found (else around itself)
    bool friendly; /// a hurt friend
    uint every = 5000;
}

/// What each piece is: its melee action, its likeness beside the board, its gossip, its abilities.
private struct Ways
{
    uint entry, melee, transform, text;
    string control;
    Way first, second;
}

private immutable Ways[12] allWays = [
    { footman, 32_227, 39_350, 8952, "Control Human Footman", { 37_406, 8, narrow: true }, { 37_414, 8 } },
    { charger, 37_143, 39_352, 10_414, "Control Human Charger", { 37_453, 8, narrow: true },
        { 37_498, 10, narrow: true } },
    { cleric, 37_147, 39_353, 10_416, "Control Human Cleric",
        { 37_455, 25, aimed: true, friendly: true, every: 20_000 },
      { 37_459, 18, narrow: true } },
    { conjurer, 37_149, 39_355, 10_417, "Control Human Conjurer", { 37_462, 20, aimed: true },
      { 37_465, 25, aimed: true, every: 15_000 } },
    { chessElemental, 37_142, 39_354, 10_413, "Control Conjured Water Elemental", { 37_427, 9 }, { 37_432, 9 } },
    { llane, 37_150, 39_356, 10_418, "Control King Llane", { 37_471, 20, every: 15_000 }, { 37_474, 10 } },
    { grunt, 32_228, 39_357, 10_425, "Control Orc Grunt", { 37_413, 8, narrow: true }, { 37_416, 8 } },
    { wolf, 37_339, 39_358, 10_439, "Control Orc Wolf", { 37_454, 8, narrow: true }, { 37_502, 10, narrow: true } },
    { necrolyte, 37_337, 39_359, 10_434, "Control Orc Necrolyte", { 37_456, 25, aimed: true, friendly: true },
      { 37_461, 18, narrow: true } },
    { warlock, 37_345, 39_361, 10_440, "Control Orc Warlock", { 37_463, 20, aimed: true },
        { 37_469, 25, aimed: true } },
    { daemon, 37_220, 39_360, 10_426, "Control Summoned Daemon", { 37_428, 9 }, { 37_434, 9 } },
    { blackhand, 37_348, 39_362, 10_442, "Control Warchief Blackhand", { 37_472, 20, every: 15_000 }, { 37_476, 10 } },
];

private ref immutable(Ways) waysOf(uint entry)
{
    foreach (ref ways; allWays)
        if (ways.entry == entry)
            return ways;
    return allWays[0];
}

/// Whether `at` is within `arc` (its whole width) ahead of `from`.
private bool ahead(Location from, Location at, float arc)
{
    auto angle = atan2(at.y - from.y, at.x - from.x) - from.orientation;
    while (angle > PI)
        angle -= 2 * PI;
    while (angle < -PI)
        angle += 2 * PI;
    return angle <= arc / 2 && angle >= -arc / 2;
}

// Medivh's words for a piece lost: the players' (first) or his own; a pawn's are one of three.
private immutable uint[2][5] lostSounds = [[10_339, 10_342], [10_349, 10_350], [10_347, 10_348], [10_351, 10_352],
    [10_345, 10_346]];
private enum : uint
{
    checkPlayers = 10_353, checkMedivh = 10_354, winPlayers = 10_355, winMedivh = 10_356, gameBegins = 10_338,
}

// ---------------------------------------------------------------------------------------------------------------
// The dungeon's part (`Karazhan.chess`)
// ---------------------------------------------------------------------------------------------------------------

/// The chess event's steps in Karazhan's dungeon script.
enum ChessStep : ubyte { reset, victory, victoryEnd }

/// The Chessboard's native aura keeps nearby players from fighting or casting with their own characters.
@gameObject("go_aura_generator")
struct Chessboard
{
    enum Step : ubyte { renew }
    @transient Schedule!Step aura;

    void on(ref GameObjectContext object, const ref Spawned e)
    {
        if (object.self.entry != chessboard)
            return;
        const state = object.askDungeon(chessState);
        if (state == EncounterState.inProgress || state == EncounterState.special)
            begin(object);
    }

    void on(ref GameObjectContext object, const ref Signal e)
    {
        if (object.self.entry != chessboard)
            return;
        if (e.id == chessBegin)
            begin(object);
        else if (e.id == chessOver)
        {
            aura.clear();
            object.maintainAuraAround(active: false);
        }
    }

    void on(ref GameObjectContext object, Step step) { object.maintainAuraAround(); }

    private void begin(ref GameObjectContext object)
    {
        aura.every(Step.renew, 1.seconds);
        object.maintainAuraAround();
    }
}

/**
 * The chess event's part of Karazhan's dungeon script: the players' side, the game begun, a piece fallen and its
 * stalker lit, the game won or lost, the board set again (CMaNGOS's `DoPrepareChessEvent`, `DoMoveChessPieceToSides`,
 * `DoFinishChessEvent`, `DoFailChessEvent`). Its handlers take the encounter's state and give the new one (-1: as
 * it was).
 */
struct ChessGame
{
    ubyte side;          /// the players' side, the first player's: 1 the Alliance, 2 the Horde
    bool friendlyReady;  /// won, and the board set again: a friendly game may be played
    ubyte[2] fallen;     /// each side's pieces fallen this game (its stalkers lit)
    @transient EntityRef medivh, controller, chest;
    @transient EntityRef[2] bars;           /// each side's status bar
    @transient EntityRef[24][2] stalkers;   /// each side's stalkers, nearest its bar first
    @transient ubyte[2] stalkerCount;

    /// The first player in decides the side.
    void entered(ref InstanceContext copy, EntityRef player)
    {
        if (side)
            return;
        side = copy.horde(player) ? 2 : 1;
        copy.checkpoint();
    }

    void loaded(ref InstanceContext copy, EntityRef creature)
    {
        Location at;
        switch (creature.entry)
        {
        case echoOfMedivh: medivh = creature; break;
        case victoryController: controller = creature; break;
        case statusBar:
            if (copy.locationOf(creature, at))
                bars[at.y < -1870 ? 1 : 0] = creature;
            break;
        case sideStalker: stalkerCount[] = 0; break; // (sorted again when one is needed)
        case furyVisual: copy.castSpell(creature, furyAura, creature); break;
        default: break;
        }
    }

    void objectLoaded(ref InstanceContext copy, EntityRef object, EncounterState state)
    {
        if (object.entry != dustCoveredChest)
            return;
        chest = object;
        if (state == EncounterState.done)
            copy.objectFlags(object, 0, ObjectFlag.noInteract);
    }

    /// Answers the pieces' and Medivh's questions; whether it was one.
    bool asked(ref InstanceContext copy, uint id, EncounterState state)
    {
        if (id == chessState)
            copy.answer(state);
        else if (id == chessSide)
            copy.answer(side);
        else if (id == chessFriendly)
            copy.answer(friendlyReady && state == EncounterState.done);
        else
            return false;
        return true;
    }

    /// A piece taken (the game begins with the first), a king struck, the board reset asked of Medivh.
    int heard(ref InstanceContext copy, const ref Signal e, EncounterState state, ref Schedule!ChessStep steps)
    {
        if (e.id == chessTaken)
        {
            if (state == EncounterState.notStarted)
                return begin(copy, friendly: false);
            if (state == EncounterState.done && friendlyReady)
                return begin(copy, friendly: true);
        }
        else if (e.id == chessCheck && medivh)
            copy.signal(medivh, chessSound, e.value == side ? checkPlayers : checkMedivh);
        else if (e.id == chessCheat && state == EncounterState.inProgress)
            cheat(copy, e.value != 0);
        else if (e.id == chessResetBoard && state == EncounterState.special)
        {
            over(copy, won: true, friendly: true, 0, steps);
            return EncounterState.done;
        }
        return -1;
    }

    /// Medivh's cheat: each of his pieces casts the Hand of Medivh on itself, or each of the players' the Fury of
    /// Medivh (its fire where it stands).
    private void cheat(ref InstanceContext copy, bool hand)
    {
        const playersHorde = side == 2;
        EntityRef[16] found;
        foreach (entry; hand == playersHorde ? alliancePieces : hordePieces)
            foreach (piece; found[0 .. copy.creaturesNear(board, entry, boardReach, found[])])
                copy.castSpell(piece, hand ? handOfMedivh : playersHorde ? furyOnHorde : furyOnAlliance, piece);
    }

    /// The pieces to their squares, the stalkers in order, Medivh to his cheats (not in a friendly game).
    private int begin(ref InstanceContext copy, bool friendly)
    {
        fallen[] = 0;
        friendlyReady = false;
        sortStalkers(copy);
        EntityRef[16] found;
        foreach (s, kinds; [alliancePieces, hordePieces])
            foreach (entry; kinds)
                foreach (piece; found[0 .. copy.creaturesNear(board, entry, boardReach, found[])])
                    copy.signal(piece, chessBegin, !friendly && s + 1 != side ? 1 : 0);
        if (medivh)
            copy.signal(medivh, chessBegin, friendly); // (no cheats in a friendly game)
        copy.signalObjects(chessboard, chessBegin);
        copy.checkpoint();
        return friendly ? EncounterState.special : EncounterState.inProgress;
    }

    /// Each side's stalkers, nearest its status bar first (those of the Horde's side south of the board's middle).
    private void sortStalkers(ref InstanceContext copy)
    {
        import std.algorithm.sorting : sort;

        EntityRef[48] found;
        stalkerCount[] = 0;
        Location[2] barAt;
        foreach (s; 0 .. 2)
            if (!bars[s] || !copy.locationOf(bars[s], barAt[s]))
                return;
        foreach (stalker; found[0 .. copy.creaturesNear(board, sideStalker, boardReach, found[])])
        {
            Location at;
            if (!copy.locationOf(stalker, at))
                continue;
            const s = at.y < -1870 ? 1 : 0;
            if (stalkerCount[s] < stalkers[s].length)
                stalkers[s][stalkerCount[s]++] = stalker;
        }
        foreach (s; 0 .. 2)
        {
            Location from = barAt[s];
            stalkers[s][0 .. stalkerCount[s]].sort!((a, b) {
                Location p, q;
                copy.locationOf(a, p);
                copy.locationOf(b, q);
                return p.distanceSq(from) < q.distanceSq(from);
            });
        }
    }

    /// A piece fell: its side's next stalker in its likeness, Medivh's words; a king's ends the game.
    int died(ref InstanceContext copy, EntityRef creature, EncounterState state, ref Schedule!ChessStep steps)
    {
        const pieceSide = sideOf(creature.entry);
        if (!pieceSide || (state != EncounterState.inProgress && state != EncounterState.special))
            return -1;
        const s = pieceSide - 1;
        if (!stalkerCount[s])
            sortStalkers(copy);
        if (bars[s] && fallen[s] < stalkerCount[s])
            copy.castSpell(bars[s], waysOf(creature.entry).transform, stalkers[s][fallen[s]++]);
        const kind = kindOf(creature.entry), theirs = pieceSide == side;
        if (kind != Kind.king)
        {
            const sound = lostSounds[kind][theirs ? 0 : 1] + (kind == Kind.pawn ? copy.random(3) : 0);
            if (medivh)
                copy.signal(medivh, chessSound, sound);
            return -1;
        }
        const friendly = state == EncounterState.special, won = friendly || !theirs;
        if (medivh && !friendly)
        {
            copy.signal(medivh, chessSound, won ? winPlayers : winMedivh);
            if (won) // "The halls of Karazhan shake, as the curse binding the doors of the Gamesman's Hall is lifted."
                copy.say(medivh, -1_532_131);
        }
        over(copy, won, friendly, pieceSide, steps);
        return won ? EncounterState.done : EncounterState.failed;
    }

    /// The game is over: Medivh's game over, the pieces stopped and let go, the squares free, the winners' fallen
    /// applauding; won, the chest and the victory lights; 35 seconds on the board set again.
    private void over(ref InstanceContext copy, bool won, bool friendly, ubyte kingSide, ref Schedule!ChessStep steps)
    {
        copy.signalObjects(chessboard, chessOver);
        if (medivh)
        {
            copy.castSpell(medivh, gameOver, medivh);
            copy.castSpell(medivh, clearBoard, medivh);
            copy.signal(medivh, chessOver);
        }
        EntityRef[64] found;
        foreach (kinds; [alliancePieces, hordePieces])
            foreach (entry; kinds)
                foreach (piece; found[0 .. copy.creaturesNear(board, entry, boardReach, found[])])
                    copy.signal(piece, chessOver);
        foreach (kind; [squareWhite, squareBlack])
            foreach (square; found[0 .. copy.creaturesNear(board, kind, boardReach, found[])])
            {
                copy.removeAura(square, disableSquare);
                copy.removeAura(square, squareUsed);
            }
        if (kingSide)
        {
            const winners = kingSide == 1 ? 1 : 0;
            foreach (stalker; stalkers[winners][0 .. stalkerCount[winners]])
                copy.emote(stalker, 21); // (applause)
        }
        if (won && !friendly)
        {
            copy.respawnObject(dustCoveredChest, 24 * 3600);
            if (chest)
                copy.objectFlags(chest, 0, ObjectFlag.noInteract);
        }
        steps.after(ChessStep.reset, 35.seconds);
        if (won)
        {
            steps.every(ChessStep.victory, 1.seconds);
            steps.after(ChessStep.victoryEnd, 30.seconds);
        }
        copy.checkpoint();
    }

    int step(ref InstanceContext copy, ChessStep step, EncounterState state, ref Schedule!ChessStep steps)
    {
        final switch (step)
        {
        case ChessStep.victory:
            if (controller)
                copy.castSpell(controller, victoryVisual, controller);
            EntityRef[8] tools;
            const count = copy.creaturesNear(board, victoryTool, boardReach, tools[]);
            foreach (i; 0 .. count ? 2 : 0)
            {
                const tool = tools[copy.random(cast(uint) count)];
                copy.castSpell(tool, boardVisual, tool);
            }
            return -1;
        case ChessStep.victoryEnd:
            steps.cancel(ChessStep.victory);
            return -1;
        case ChessStep.reset:
            return setAgain(copy, state);
        }
    }

    /// The board set again: the fallen pieces back, the others to their places, the stalkers plain.
    private int setAgain(ref InstanceContext copy, EncounterState state)
    {
        foreach (kinds; [alliancePieces, hordePieces])
            foreach (entry; kinds)
                copy.respawnKilled(entry);
        EntityRef[16] found;
        foreach (kinds; [alliancePieces, hordePieces])
            foreach (entry; kinds)
                foreach (piece; found[0 .. copy.creaturesNear(board, entry, boardReach, found[])])
                    copy.signal(piece, chessHome);
        foreach (s; 0 .. 2)
            foreach (stalker; stalkers[s][0 .. stalkerCount[s]])
                foreach (ref ways; allWays)
                    copy.removeAura(stalker, ways.transform);
        fallen[] = 0;
        if (state == EncounterState.failed)
            return EncounterState.notStarted;
        if (state == EncounterState.done)
            friendlyReady = true;
        copy.checkpoint();
        return -1;
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The pieces
// ---------------------------------------------------------------------------------------------------------------

/// A chess piece: on its square once the game begins, its two abilities in turn while nobody controls it, its moves
/// (Medivh's pieces), its walk to the square it named, its death; controlled by a player who asked it.
@creature("npc_king_llane", "npc_warchief_blackhand", "npc_human_conjurer", "npc_orc_warlock", "npc_human_footman",
    "npc_orc_grunt", "npc_water_elemental", "npc_summoned_daemon", "npc_human_charger", "npc_orc_wolf",
    "npc_human_cleric", "npc_orc_necrolyte")
struct ChessPiece
{
    // own timers: the pieces never enter combat; their moves and abilities go by the game (CMaNGOS's command timers).
    enum Step : ubyte { order, ability, arrive, watch }
    Schedule!Step steps;
    Location home;
    EntityRef square, controller;
    float facing = 0;
    bool playing, firstWay = true, checked, ownMoves;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.locationOf(me.self, home);
        still(me);
    }
    void on(ref CreatureContext me, const ref Reset e) { still(me); }
    private void still(ref CreatureContext me)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.scriptedCharm(on: true);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == chessBegin)
            begin(me, e.value != 0);
        else if (e.id == chessOver)
        {
            playing = false;
            steps.clear();
            me.removeAura(me.self, attackTimer);
            if (controller)
                me.removeAura(me.self, controlPiece);
            freePlayer(me);
        }
        else if (e.id == chessHome)
        {
            square = EntityRef.init;
            me.teleport(home);
        }
    }

    /// On its square, its attack timer going, its abilities (nobody controlling it) and moves (Medivh's) begun.
    private void begin(ref CreatureContext me, bool moves)
    {
        playing = firstWay = true;
        checked = false;
        ownMoves = moves;
        steps.clear();
        square = me.creatureNearby(squareBlack, 2);
        if (!square)
            square = me.creatureNearby(squareWhite, 2);
        if (square)
        {
            me.castAs(square, disableSquare, square, triggered: true);
            me.castAs(square, squareUsed, square, triggered: true);
        }
        me.castSelf(attackTimer, triggered: true);
        if (controller)
            steps.every(Step.watch, 1.seconds);
        else
            resume();
    }

    private void resume()
    {
        steps.after(Step.ability, 1.seconds);
        if (ownMoves)
            steps.every(Step.order, 1.seconds, 5.seconds);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == moveToSquare && e.caster.isCreature)
        {
            if (square && square != e.caster)
            {
                me.removeAura(square, disableSquare);
                me.removeAura(square, squareUsed);
            }
            square = e.caster;
            facing = me.location.orientation;
            steps.after(Step.arrive, 2.seconds);
        }
        else if (e.spell == controlPiece && e.caster.isPlayer)
        {
            controller = e.caster;
            me.reactState(Reaction.passive);
            steps.cancel(Step.order);
            steps.cancel(Step.ability);
            steps.every(Step.watch, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != controlPiece || !controller)
            return;
        freePlayer(me);
        steps.cancel(Step.watch);
        if (playing)
            resume();
    }

    /// The player who controlled it out of the waiting room, a while before another piece (CMaNGOS's Control
    /// Piece's end; its death, when the aura's end is not heard).
    private void freePlayer(ref CreatureContext me)
    {
        if (!controller)
            return;
        me.removeAura(controller, controlPiece);
        me.removeAura(controller, inGame);
        me.castAs(controller, recentlyInGame, controller, triggered: true);
        controller = EntityRef.init;
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.watch: // (its player let it go: its own Control Piece goes too)
            if (controller && !me.hasAura(controller, controlPiece))
                me.removeAura(me.self, controlPiece);
            break;
        case Step.arrive:
            Location at;
            if (square && me.locationOf(square, at))
            {
                me.castSpell(moveMarker, square, triggered: true);
                me.moveNow(at, 1, run: false);
            }
            break;
        case Step.order:
            if (playing && !controller)
                order(me);
            break;
        case Step.ability:
            if (!playing || controller)
                break;
            const ways = waysOf(me.self.entry);
            const next = use(me, firstWay ? ways.first : ways.second);
            firstWay = !firstWay;
            steps.after(Step.ability, next.msecs);
            break;
        }
    }

    /// Medivh's piece: it turns to an enemy beside it, or now and then moves toward the nearest enemy.
    private void order(ref CreatureContext me)
    {
        if (const foe = foeAhead(me, 5, PI))
            return me.face(foe);
        if (me.random(100) >= 15)
            return;
        if (const to = squareToward(me))
            me.castSpell(chessMove, to, triggered: true);
    }

    /// Casts an ability if it has a target; how long until the next.
    private uint use(ref CreatureContext me, const Way way)
    {
        const target = way.friendly ? friendHurt(me, way.range) : foeAhead(me, way.range, way.narrow ? PI / 12 : PI);
        if (!target)
            return 5000;
        me.castSpell(way.spell, way.aimed ? target : me.self);
        return way.every;
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1)
            return;
        if (const foe = foeAhead(me, 5, PI))
            me.face(foe);
        else
            me.faceAngle(facing);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        const entry = me.self.entry;
        if (checked || !playing || (entry != llane && entry != blackhand) || !e.attacker.isCreature || !e.amount)
            return;
        checked = true;
        me.signalDungeon(chessCheck, sideOf(entry));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        playing = false;
        steps.clear();
        if (square)
        {
            me.removeAura(square, disableSquare);
            me.removeAura(square, squareUsed);
        }
        freePlayer(me);
        me.despawn(10_000);
    }

    /// Whether a player may take it now: a king begins a game, the others follow in it.
    private bool free(ref CreatureContext me)
    {
        const state = me.askDungeon(chessState), mine = me.askDungeon(chessSide) == sideOf(me.self.entry);
        return kindOf(me.self.entry) == Kind.king
            ? (state == EncounterState.notStarted && mine) || me.askDungeon(chessFriendly) != 0
            : (state == EncounterState.inProgress && mine) || state == EncounterState.special;
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        if (me.hasAura(e.player, recentlyInGame) || me.hasAura(me.self, controlPiece))
            return;
        const ways = waysOf(me.self.entry);
        GossipMenu menu;
        if (free(me))
            menu.add(GossipIcon.chat, ways.control, 1);
        me.sendGossip(e.player, ways.text, menu, withQuests: false);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 1 || me.hasAura(me.self, controlPiece) || me.hasAura(e.player, recentlyInGame) || !free(me))
            return; // (the game may have ended with the menu open)
        me.castAs(e.player, inGame, e.player, triggered: true);
        me.castAs(e.player, controlPiece, me.self, triggered: true);
        me.signalDungeon(chessTaken);
    }

    /// An enemy piece within `range` and `arc` ahead, one at random.
    private EntityRef foeAhead(ref CreatureContext me, float range, float arc)
    {
        const here = me.location;
        EntityRef[16] found, hits;
        size_t n;
        foreach (entry; sideOf(me.self.entry) == 1 ? hordePieces : alliancePieces)
            foreach (foe; found[0 .. me.creaturesNearby(entry, range, found[])])
            {
                Location at;
                if (n < hits.length && me.locationOf(foe, at) && ahead(here, at, arc))
                    hits[n++] = foe;
            }
        return n ? hits[me.random(cast(uint) n)] : EntityRef.init;
    }

    /// A hurt piece of its side within `range` before it, one at random.
    private EntityRef friendHurt(ref CreatureContext me, float range)
    {
        const here = me.location;
        EntityRef[16] found, hits;
        size_t n;
        foreach (entry; sideOf(me.self.entry) == 1 ? alliancePieces : hordePieces)
            foreach (friend; found[0 .. me.creaturesNearby(entry, range, found[])])
            {
                Location at;
                if (n < hits.length && me.healthPercentOf(friend) < 100 && me.locationOf(friend, at)
                    && ahead(here, at, PI))
                    hits[n++] = friend;
            }
        return n ? hits[me.random(cast(uint) n)] : EntityRef.init;
    }

    /// The free square within its reach (15 yards for a queen or a knight, else 10) nearest the nearest enemy.
    private EntityRef squareToward(ref CreatureContext me)
    {
        const kind = kindOf(me.self.entry);
        const reach = kind == Kind.queen || kind == Kind.knight ? 15 : 10;
        EntityRef[64] found;
        EntityRef nearest;
        float best = float.max;
        foreach (entry; sideOf(me.self.entry) == 1 ? hordePieces : alliancePieces)
            foreach (foe; found[0 .. me.creaturesNearby(entry, 100, found[])])
                if (me.distanceTo(foe) < best)
                {
                    best = me.distanceTo(foe);
                    nearest = foe;
                }
        Location target;
        if (!nearest || !me.locationOf(nearest, target))
            return EntityRef.init;
        EntityRef chosen;
        best = float.max;
        foreach (kindOfSquare; [squareWhite, squareBlack])
            foreach (square; found[0 .. me.creaturesNearby(kindOfSquare, reach, found[])])
            {
                Location at;
                if (!me.hasAura(square, squareUsed) && me.locationOf(square, at) && at.distanceSq(target) < best)
                {
                    best = at.distanceSq(target);
                    chosen = square;
                }
            }
        return chosen;
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The Echo of Medivh
// ---------------------------------------------------------------------------------------------------------------

/// The Echo of Medivh: his words for the game, his cheats every 90 seconds of it; asked, the board reset after a
/// friendly game.
@creature("npc_echo_of_medivh")
struct EchoOfMedivh
{
    // own timers: his cheat each 90 seconds while a game is on (he never fights).
    enum Step : ubyte { cheat }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == chessBegin)
        {
            me.playSound(gameBegins);
            steps.clear();
            if (!e.value)
                steps.every(Step.cheat, 90.seconds);
        }
        else if (e.id == chessOver)
            steps.clear();
        else if (e.id == chessSound)
            me.playSound(e.value);
    }

    /// His cheat: the Hand of Medivh on his pieces or the Fury of Medivh at the players' (the dungeon's part), his
    /// words and emote.
    void on(ref CreatureContext me, Step step)
    {
        me.signalDungeon(chessCheat, me.random(2));
        static immutable uint[3] cheats = [10_357, 10_358, 10_359];
        me.playSound(cheats[me.random(3)]);
        me.say(-1_532_132); // "Echo of Medivh cheats!"
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        const state = me.askDungeon(chessState);
        GossipMenu menu;
        if (state == EncounterState.special)
            menu.add(GossipIcon.chat, "Please reset the chess board, we would like to play again.", 1); // (20558)
        const beaten = state == EncounterState.done || state == EncounterState.special;
        me.sendGossip(e.player, beaten ? 10_718 : 10_506, menu, withQuests: false);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action == 1)
            me.signalDungeon(chessResetBoard);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The chess spells
// ---------------------------------------------------------------------------------------------------------------

/// Control Piece (30019): its end on the piece, or on the player who controls it, takes the player out of the
/// waiting room, a while before another piece (CMaNGOS's `SpellAuras` case).
@spell("spell_chess_control_piece") @spellIds(controlPiece)
struct ChessControlPiece
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        const player = e.target.isPlayer ? e.target : e.caster;
        if (!player.isPlayer || e.effect != (e.target.isPlayer ? 1 : 2))
            return;
        if (!e.target.isPlayer)
            it.removeAura(player, controlPiece);
        it.removeAura(player, inGame);
        it.castSpell(player, recentlyInGame, player);
    }
}

/// Move (30012): the square named answers the piece (Move to Square).
@spell("spell_chess_move") @spellIds(chessMove)
struct ChessMove
{
    void on(ref SpellContext it, const ref EffectHit e) { it.castSpell(e.target, moveToSquare, e.caster); }
}

/// A player's piece's Move (37144 knight, 37146 pawn, 37148 queen, 37151 rook, 37152 bishop, 37153 king): at the
/// free square nearest where the player pointed, the piece's Move.
@spell("spell_chess_player_move") @spellIds(37_144, 37_146, 37_148, 37_151, 37_152, 37_153)
struct ChessPlayerMove
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (it.hasAura(e.target, squareUsed))
            it.exclude();
    }
    void on(ref SpellContext it, const ref EffectHit e) { it.castSpell(e.caster, chessMove, e.target); }
}

/// Chess: Move to Square (30253): the square is taken, and the piece's moves cool down (it walks there itself,
/// `ChessPiece`).
@spell("spell_chess_move_to_square")
struct ChessMoveToSquare
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.castSpell(e.caster, disableSquare, e.caster);
        it.castSpell(e.caster, squareUsed, e.caster);
        it.castSpell(e.target, moveCooldown, e.target, triggered: false);
    }
}

/// Change Facing (30284): the square nearest where the player pointed turns the piece to it (Chess: Face Square).
@spell("spell_chess_change_facing") @spellIds(changeFacing)
struct ChessChangeFacing
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0)
            it.castSpell(e.target, faceSquare, e.caster);
    }
}

/// Chess: Face Square (30270): the piece faces the square.
@spell("spell_chess_face_square")
struct ChessFaceSquare
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        const from = it.location(e.target), to = it.location(e.caster);
        it.turn(e.target, atan2(to.y - from.y, to.x - from.x) - from.orientation);
    }
}

/// The pieces' attack timer (32226): each three seconds, Take Action.
@spell("spell_chess_attack_timer") @spellIds(attackTimer)
struct ChessAttackTimer
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        it.castSpell(e.target, takeAction, e.target);
    }
}

/// Karazhan - Chess NPC AI, Take action (melee) (32225): the piece's own melee action.
@spell("spell_karazhan_chess_take_action_melee")
struct ChessTakeAction
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (sideOf(e.target.entry))
            it.castSpell(e.target, waysOf(e.target.entry).melee, e.target);
    }
}

/// A piece's melee action (one each): its Melee Attack at the enemy before it.
@spell("spell_chess_melee_action") @spellIds(32_227, 37_142, 37_143, 37_147, 37_149, 37_150, 32_228, 37_220, 37_337,
    37_339,
    37_345, 37_348)
struct ChessMeleeAction
{
    void on(ref SpellContext it, const ref EffectHit e) { it.castSpell(e.caster, meleeDamage, e.target); }
}

/// The Fury of Medivh's fire (39383): every five seconds, Burning Flames.
@spell("spell_chess_fury_of_medivh") @spellIds(furyAura)
struct ChessFuryOfMedivh
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        it.castSpell(e.target, burningFlames, e.target);
    }
}

/// Burning Flames (39384): it burns the pieces in the fire, once each.
@spell("spell_chess_burning_flames") @spellIds(burningFlames)
struct ChessBurningFlames
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (e.effect != 0 || !sideOf(e.target.entry))
            it.setAmount(0);
    }
}

unittest
{
    assert(sideOf(llane) == 1 && sideOf(blackhand) == 2 && sideOf(sideStalker) == 0);
    assert(kindOf(warlock) == Kind.queen && kindOf(chessElemental) == Kind.rook);
    assert(waysOf(necrolyte).first.spell == 37_456 && waysOf(daemon).melee == 37_220);
    const facingEast = Location(0, 0, 0, 0);
    assert(ahead(facingEast, Location(5, 0.3, 0), PI / 12));
    assert(!ahead(facingEast, Location(5, 3, 0), PI / 12));
    assert(ahead(facingEast, Location(1, 4, 0), PI) && !ahead(facingEast, Location(-1, 4, 0), PI));
}
