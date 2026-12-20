/// The native Chessboard aura follows nearby players for the duration of a match.
module dmangos.world.tests.realchessboard;

version (unittest):

version (ClientTbc):

unittest
{
    import core.time : seconds;
    import dmangos.content.karazhanchess : chessSide, chessState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.scripting : EncounterState;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;
    import std.format : format;

    if (!haveRealData())
        return;

    enum uint karazhan = 532, boardEntry = 185_324, kingLlane = 21_684, blackhand = 21_752, gameInSession = 39_331;
    enum blocked = UnitFlags.silenced | UnitFlags.pacified;
    const kingAt = spawnOf(karazhan, kingLlane);
    auto raid = new Scene(karazhan, kingAt, [classWarrior, classWarrior], 70);
    const board = raid.objects(boardEntry)[0];
    const outside = Position(board.position.x, board.position.y + 70, board.position.z);
    raid.moveHero(1, outside);
    auto king = raid.the(kingLlane);
    raid.moveHero(0, king.position);
    assert(raid.ask(chessSide) == 1, "the first Alliance player claims King Llane's side");
    const menus = raid.opcodes.get(Opcode.SMSG_GOSSIP_MESSAGE, 0);
    raid.gossip(king, [0]);
    assert(raid.opcodes.get(Opcode.SMSG_GOSSIP_MESSAGE, 0) > menus,
        format!"the king is interactable (flags %x, AI %s)"(king.values.unitFlags, king.ai.behaviourName));
    assert(raid.ask(chessState) == EncounterState.inProgress,
        format!"taking the king starts the match (state %s)"(raid.ask(chessState)));
    assert(raid.hero().auras.find(gameInSession, board.guid) !is null
        && (raid.hero().values.unitFlags & blocked) == blocked);
    assert(raid.hero().auras.find(30_532) !is null, "taking King Llane still gives control of the piece");
    assert(raid.hero(1).auras.find(gameInSession) is null, "a player outside the board's radius may still fight");

    raid.moveHero(1, kingAt);
    assert(raid.runUntil(() => raid.hero(1).auras.find(gameInSession, board.guid) !is null, 2.seconds));
    raid.moveHero(1, outside);
    assert(raid.runUntil(() => raid.hero(1).auras.find(gameInSession) is null, 2.seconds));
    assert(!(raid.hero(1).values.unitFlags & blocked));
    raid.moveHero(1, kingAt);
    assert(raid.runUntil(() => raid.hero(1).auras.find(gameInSession, board.guid) !is null, 2.seconds));

    raid.kill(raid.the(blackhand));
    assert(raid.runUntil(() => raid.ask(chessState) == EncounterState.done, 3.seconds));
    assert(raid.hero().auras.find(gameInSession) is null && raid.hero(1).auras.find(gameInSession) is null);
    assert(!(raid.hero().values.unitFlags & blocked) && !(raid.hero(1).values.unitFlags & blocked));
}
