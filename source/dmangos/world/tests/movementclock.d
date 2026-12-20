/// Clock skips sent by a game client, as the mover's observers receive them.
module dmangos.world.tests.movementclock;

version (unittest):

import std.algorithm.searching : canFind;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.clientversion : byVersion;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.objects.movement : MovementFlags, MovementInfo, Position;
import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase, ServerPacketRead, TestClient;

private void skipTime(ref TestClient client, ulong guid, uint elapsed)
{
    ByteWriter request;
    static if (byVersion!(0, 0, 1))
        request.putPackedGuid(guid);
    else
        request.put(guid);
    request.put(elapsed);
    client.write(Opcode.CMSG_MOVE_TIME_SKIPPED, request.data);
}

private void sawSkip(ref TestClient client, ulong mover, uint elapsed)
{
    foreach (p; client.read())
        if (p.opcode == Opcode.MSG_MOVE_TIME_SKIPPED)
        {
            auto r = ByteReader(p.body_);
            assert(r.readPackedGuid() == mover && r.read!uint == elapsed && r.remaining == 0);
            return;
        }
    assert(0, "the observer received no movement clock skip");
}

private bool includesSkip(ServerPacketRead[] packets)
{
    return packets.canFind!(p => p.opcode == Opcode.MSG_MOVE_TIME_SKIPPED);
}

unittest
{
    auto db = newDatabase();
    auto world = newCreationContext(db);
    const at = Position(-8948, -132, 83);
    auto rider = loggedIn(world, db, 90, "Mover", at);
    auto target = loggedIn(world, db, 91, "Target", at);
    auto watcher = loggedIn(world, db, 92, "Witness", at);
    auto me = rider.session.character, victim = target.session.character;
    rider.read();
    target.read();
    me.state.movement.time = 1200;

    skipTime(rider, me.state.guid, 475);
    assert(me.state.movement.time == 1675 && me.state.position == at);
    sawSkip(watcher, me.state.guid, 475);
    assert(!includesSkip(rider.read()), "the sending client already knows its own clock skip");
    skipTime(rider, victim.state.guid, 690);
    assert(!includesSkip(watcher.read()) && me.state.movement.time == 1675);

    me.pets.takePlayerPossession(victim, null);
    rider.read();
    target.read();
    watcher.read();
    victim.state.movement.time = 2200;
    skipTime(target, victim.state.guid, 125);
    assert(!includesSkip(watcher.read()) && victim.state.movement.time == 2200);
    skipTime(rider, victim.state.guid, 575);
    assert(victim.state.movement.time == 2775 && me.state.movement.time == 1675);
    sawSkip(watcher, victim.state.guid, 575);
    sawSkip(target, victim.state.guid, 575);
    assert(!includesSkip(rider.read()));
}

static if (byVersion!(1, 0, 0))
unittest
{
    import dmangos.protocol.update : UpdateType;
    import dmangos.world.objects.gameobject : GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.transports : ShipObject;

    auto db = newDatabase();
    auto world = newCreationContext(db);
    const at = Position(-8948, -132, 83);
    auto rider = loggedIn(world, db, 90, "Mover", at);
    auto watcher = loggedIn(world, db, 92, "Witness", at);
    auto me = rider.session.character;
    const def = GameObjectTemplate(entry: 176_495, type: GameObjectType.moTransport);
    auto ship = new ShipObject(&def, 300_000, at, () => 400u);
    me.currentMap.addEverywhere(ship);
    rider.read();
    watcher.read();

    MovementInfo boarded;
    boarded.flags = MovementFlags.onTransport;
    boarded.position = at;
    boarded.transportGuid = ship.guid;
    ByteWriter movement;
    boarded.write(movement);
    rider.write(Opcode.MSG_MOVE_HEARTBEAT, movement.data);
    rider.read();
    watcher.read();
    skipTime(rider, me.state.guid, 250);
    auto refresh = rider.read();
    assert(refresh.length == 2 && refresh.allUpdates && watcher.read().length == 0);
    auto leftSight = ByteReader(refresh[0].body_), cameBack = ByteReader(refresh[1].body_);
    assert(leftSight.read!uint == 1 && cameBack.read!uint == 1);
    leftSight.skip(1);
    cameBack.skip(1);
    assert(leftSight.read!ubyte == UpdateType.outOfRangeObjects && leftSight.read!uint == 1
        && leftSight.readPackedGuid() == ship.guid);
    assert(cameBack.read!ubyte == UpdateType.createObject && cameBack.readPackedGuid() == ship.guid);

    skipTime(rider, me.state.guid, 500);
    sawSkip(watcher, me.state.guid, 500);
    assert(rider.read().length == 0 && me.state.movement.transportGuid == ship.guid);
}

private bool allUpdates(ServerPacketRead[] packets)
{
    return !packets.canFind!(p => p.opcode != Opcode.SMSG_UPDATE_OBJECT);
}
