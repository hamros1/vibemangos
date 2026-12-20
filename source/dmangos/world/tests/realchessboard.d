/// The native Chessboard aura follows nearby players for the duration of a match.
module dmangos.world.tests.realchessboard;

version (unittest):

import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1)):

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

version (ClientWotlk) unittest
{
    import core.time : msecs, seconds;
    import dmangos.bytes : ByteWriter;
    import dmangos.content.karazhanchess : chessFriendly, chessSide, chessState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.protocol.spell : ClientCastSpell, SpellTargets, TargetFlags;
    import dmangos.scripting : EncounterState;
    import dmangos.world.character.loothandlers : ClientLootSlot;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientNpcGuid;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    if (!haveRealData())
        return;

    enum uint karazhan = 532, blackhand = 21_752, llane = 21_684, grunt = 17_469, chestEntry = 185_119;
    enum uint control = 30_019, inGame = 30_532, recentlyPlayed = 30_529, occupied = 39_400;
    enum ubyte orc = 2;
    const start = spawnOf(karazhan, blackhand);
    auto raid = new Scene(karazhan, start, [classWarrior, classWarrior], 70, cluster: true, race: orc);
    assert(raid.ask(chessSide) == 2 && !raid.objects(chestEntry).length);
    const before = raid.savedData();
    auto king = raid.the(blackhand);
    raid.gossip(king, [0]);
    assert(raid.ask(chessState) == EncounterState.inProgress && king.petOwner == raid.hero().guid);
    assert(raid.runUntil(() => raid.savedData() != before, 3.seconds));

    const kingAt = king.position;
    import std.algorithm.searching : find;

    auto pawn = raid.the(grunt);
    raid.moveHero(1, pawn.position);
    raid.heroes[1].write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(pawn.guid));
    raid.heroes[1].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: pawn.guid, option: 0));
    assert(pawn.petOwner == raid.hero(1).guid);
    const pawnAt = pawn.position;
    auto freeSquares = (raid.all(17_208) ~ raid.all(17_305)).find!(square => square.auras.find(occupied) is null
        && Scene.distance(pawnAt, square.position) < 7 && Scene.distance(pawnAt, square.position) > 2);
    assert(freeSquares.length, "a vacant square within the grunt's reach");
    const at = freeSquares[0].position;
    ClientPetCastSpell move;
    move.guid = pawn.guid;
    move.castCount = 1;
    move.spell = 37_146;
    move.targets = SpellTargets(mask: TargetFlags.destLocation, dest: [at.x, at.y, at.z]);
    const movement = move.encode();
    raid.heroes[1].write(movement.opcode, movement.body_);
    assert(raid.runUntil(() => Scene.distance(pawn.position, at) < 1, 4.seconds),
        "the grunt moves under the player's control");

    ClientPetCastSpell attack;
    attack.guid = king.guid;
    attack.castCount = 2;
    attack.spell = 37_476;
    attack.targets = SpellTargets(mask: TargetFlags.unit, unit: king.guid);
    const order = attack.encode();
    raid.heroes[0].write(order.opcode, order.body_);
    assert(raid.runUntil(() => raid.castBy(blackhand, 37_476), 2.seconds), "Blackhand obeys the Cleave button");

    ByteWriter cancel;
    cancel.put(control);
    raid.heroes[1].write(Opcode.CMSG_CANCEL_AURA, cancel.data);
    assert(raid.runUntil(() => !pawn.petOwner && raid.hero(1).auras.find(inGame) is null, 2.seconds));
    assert(raid.hero(1).auras.find(recentlyPlayed) !is null && raid.ask(chessState) == EncounterState.inProgress);

    raid.restartAfterCrash();
    raid.run(2.seconds);
    assert(raid.ask(chessState) == EncounterState.notStarted && !raid.objects(chestEntry).length);
    king = raid.the(blackhand);
    assert(!king.petOwner && Scene.distance(king.position, kingAt) < 1 && raid.hero().auras.find(inGame) is null);
    raid.moveHero(0, king.position);
    raid.gossip(king, [0]);
    assert(raid.ask(chessState) == EncounterState.inProgress && king.petOwner == raid.hero().guid);
    raid.kill(raid.the(llane));
    assert(raid.runUntil(() => raid.ask(chessState) == EncounterState.done, 3.seconds));
    assert(raid.objects(chestEntry).length == 1);

    raid.restartAfterCrash();
    assert(raid.ask(chessState) == EncounterState.done && raid.ask(chessFriendly) == 1);
    assert(raid.doorOpen(184_277) && raid.objects(chestEntry).length == 1);
    auto reward = raid.objects(chestEntry)[0];
    void openReward()
    {
        raid.moveHero(0, reward.position);
        const cast_ = ClientCastSpell(1, 3_365, 0,
            SpellTargets(mask: TargetFlags.gameObject, gameObject: reward.guid)).encode();
        raid.heroes[0].write(cast_.opcode, cast_.body_);
    }
    openReward();
    assert(raid.runUntil(() => reward.loot !is null && reward.loot.items.length >= 2, 8.seconds));
    auto first = reward.loot.items[0], second = reward.loot.items[1];
    const firstItem = first.itemId, secondItem = second.itemId;
    const firstCount = first.count, secondCount = second.count;
    const firstSlot = first.slot, secondSlot = second.slot;
    raid.heroes[0].write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(firstSlot));
    raid.run(200.msecs);
    assert(raid.hero().inventory.count(firstItem) == firstCount);

    raid.restartAfterCrash();
    assert(raid.objects(chestEntry).length == 1);
    reward = raid.objects(chestEntry)[0];
    const owner = raid.hero().guid;
    assert(reward.loot !is null && owner !in reward.loot.itemInSlot(firstSlot).allowed);
    assert(reward.loot.itemInSlot(secondSlot).itemId == secondItem && owner in reward.loot.itemInSlot(secondSlot).allowed);
    openReward();
    raid.run(6.seconds);
    raid.heroes[0].write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(secondSlot));
    raid.run(200.msecs);
    assert(raid.hero().inventory.count(secondItem) == secondCount && owner !in reward.loot.itemInSlot(secondSlot).allowed);
}
