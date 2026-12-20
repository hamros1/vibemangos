/// Karazhan's chess event on the expansion clients and their imported worlds: King Llane taken, Medivh's pieces
/// moving and striking, his cheat, a pawn's stalker lit, his king fallen (the curse lifted, the exit door open, the
/// board set again for a friendly game); and a game lost (the player let go, the board set again).
module dmangos.world.tests.realrules_chess;

import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1)):

import std.format : format;
import dmangos.bytes : ByteWriter;
import dmangos.content.karazhanchess : chessFriendly, chessState;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.tests.encountertestparty : Party;

private enum uint karazhan = 532, kingLlane = 21684, blackhand = 21752, grunt = 17469;

private Party party(WorldData d, ClientData c)
{
    auto p = new Party(d, c, karazhan, Position(-11097, -1893, 220.7));
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

private int ask(Party p, uint id)
{
    return p.world.askDungeon(p.map.instanceId, EntityRef.init, id);
}

/// The first player talks to `npc`: its menu, or its option `option`.
private void talk(Party p, ulong npc, int option = -1)
{
    ByteWriter b;
    b.put(npc);
    if (option >= 0)
    {
        b.put(uint(0));
        b.put(uint(option));
    }
    p.players[0].fromHome(cast(ushort)(option >= 0 ? Opcode.CMSG_GOSSIP_SELECT_OPTION : Opcode.CMSG_GOSSIP_HELLO),
        b.data.dup);
    p.tick();
}

/// The first player asks King Llane to be controlled: the game begins.
private Creature takeLlane(Party p)
{
    auto llane = p.mobs(kingLlane)[0];
    assert(llane.ai.behaviourName.length, "King Llane has his script");
    talk(p, llane.guid);
    talk(p, llane.guid, 0);
    p.tick();
    auto me = p.players[0].character;
    assert(llane.petOwner == me.state.guid, "the first player controls King Llane");
    assert(me.state.auras.find(30_532) !is null, "the player is in the game (In Game)");
    assert(ask(p, chessState) == EncounterState.inProgress, "the game begins");
    return llane;
}

private GameObject objectOf(Party p, uint entry)
{
    foreach (one; p.map.objectsNear(Position(-11080, -1876, 220), 200))
        if (auto go = cast(GameObject) one)
            if (go.spawn.entry == entry)
                return go;
    assert(false, format!"no object %s"(entry));
}

private bool stalkerLit(Party p, uint transform)
{
    foreach (c; p.map.creaturesNear(Position(-11080, -1876, 220), 80))
        if (c.alive && c.spawn.entry == 22_519 && c.auras.find(transform) !is null)
            return true;
    return false;
}

private void win(WorldData d, ClientData c)
{
    auto p = party(d, c);
    Position[ulong] start;
    foreach (entry; [grunt, 21_748u, 21_747, 21_750, 21_726, blackhand])
        foreach (piece; p.mobs(entry))
            start[piece.guid] = piece.position;
    assert(start.length == 16, format!"Medivh's sixteen pieces, not %s"(start.length));
    takeLlane(p);
    bool moved()
    {
        foreach (guid, at; start)
            if (auto piece = p.map.creatureAt(guid))
                if (piece.alive && (piece.position.x - at.x) ^^ 2 + (piece.position.y - at.y) ^^ 2 > 4)
                    return true;
        return false;
    }
    foreach (_; 0 .. 1200)
        if (!moved())
            p.tick();
    assert(moved(), format!"a piece of Medivh moves (casts %s)"(p.log.casts));
    foreach (_; 0 .. 600)
        if (!p.sawCast(32_247))
            p.tick();
    assert(p.sawCast(32_247), format!"a melee action strikes (casts %s)"(p.log.casts));
    bool cheated() { return p.sawCast(39_339) || p.sawCast(39_343) || p.sawCast(39_345); }
    foreach (_; 0 .. 1000)
        if (!cheated())
            p.tick();
    assert(cheated(), format!"Medivh cheats (casts %s, heard %s)"(p.log.casts, p.heardWords("Echo of Medivh cheats!")));
    assert(p.heardWords("Echo of Medivh cheats!"), "his cheat's emote");
    auto pawn = p.mobs(grunt)[0];
    p.hit(pawn, pawn.values.health);
    p.waitUntil(() => stalkerLit(p, 39_357), 3, "a stalker beside the board in the grunt's likeness");
    // (beside Medivh, to see his emote, wherever his wander took him on this check's terrain)
    p.move(0, p.mobs(16_816)[0].position);
    p.tick();
    auto king = p.mobs(blackhand)[0];
    p.hit(king, king.values.health);
    p.waitUntil(() => ask(p, chessState) == EncounterState.done, 3, "his king fallen wins the game");
    assert(p.heard(20_430), "the curse binding the doors lifted");
    assert(objectOf(p, 184_277).goState == 0, "the Gamesman's Hall's exit door open");
    auto me = p.players[0].character;
    p.waitUntil(() => me.state.auras.find(30_532) is null, 3, "the player let go of King Llane");
    p.waitUntil(() => ask(p, chessFriendly) == 1, 40, "the board set again for a friendly game");
    assert(p.mobs(grunt).length == 8, "the grunt back");
}

private void lose(WorldData d, ClientData c)
{
    auto p = party(d, c);
    auto llane = takeLlane(p);
    p.hit(llane, llane.values.health);
    p.waitUntil(() => ask(p, chessState) == EncounterState.failed, 3, "the players' king fallen loses the game");
    auto me = p.players[0].character;
    assert(me.state.auras.find(30_532) is null, "the player out of the game");
    assert(me.state.auras.find(30_529) !is null, "Recently In Game");
    p.waitUntil(() => ask(p, chessState) == EncounterState.notStarted, 40, "the board set again");
    assert(p.mobs(kingLlane).length == 1, "King Llane back");
}

void checkChess(WorldData d, ClientData c)
{
    win(d, c);
    lose(d, c);
}

version (ClientWotlk) version (unittest) unittest
{
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;

    if (haveRealData())
    {
        auto lab = RealWorld.make();
        checkChess(lab.context.worldData, lab.context.editClientData);
    }
}
