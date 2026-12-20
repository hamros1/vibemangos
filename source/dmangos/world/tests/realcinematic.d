/// Cinematic camera requests and object visibility with tracks extracted from each supported client.
module dmangos.world.tests.realcinematic;

version (unittest):

import core.time : msecs, seconds;
import std.algorithm.searching : canFind;
import dmangos.auth.accounts : AccountLevel;
import dmangos.bytes : ByteReader;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.character.player : CharacterData;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realspelltests : RealWorld, haveRealData;
import dmangos.world.tests.testclient : loggedIn;
import dmangos.world.tests.testdata : raceHuman, classWarrior;

unittest
{
    import dmangos.protocol.packet : ClientGuid;
    import std.process : environment;

    if (!environment.get("DMANGOS_TEST_NATIVE_CAMERAS").length || !haveRealData())
        return;
    auto world = RealWorld.make();
    auto clock = &world.now;
    world.context.clock = () => *clock;

    const client = world.context.clientData;
    const sequence = client.introCinematic(raceHuman, classWarrior);
    const track = client.cinematicPositions.camera(sequence, 0);
    assert(sequence != 0 && track.length > 1, "the native Human intro track must be extracted");

    const first = track[0].position;
    const last = track[$ - 1].position;
    const range = world.context.settings.visibilityDistance;
    const body = Position(first.x + 7 * range, first.y, first.z);
    auto map = world.context.map(0);
    const rock = GameObjectTemplate(entry: 40, type: GameObjectType.generic, displayId: 1, name: "Marker");
    GameObjectTemplate projector = {entry: 41, type: GameObjectType.camera, displayId: 1, name: "Projector"};
    projector.data[1] = cast(int) sequence;
    const firstSpawn = GameObjectSpawn(921, rock.entry, 0, first.x, first.y, first.z);
    const lastSpawn = GameObjectSpawn(922, rock.entry, 0, last.x, last.y, last.z);
    const cameraSpawn = GameObjectSpawn(923, projector.entry, 0, body.x, body.y, body.z);
    auto firstRock = new GameObject(firstSpawn, &rock);
    auto lastRock = new GameObject(lastSpawn, &rock);
    auto camera = new GameObject(cameraSpawn, &projector);
    map.addObject(firstRock);
    map.addObject(lastRock);
    map.addObject(camera);

    auto viewer = loggedIn(world.context, world.db, 93, "Cineviewer", body, AccountLevel.player, raceHuman, 0, 60,
        (ref CharacterData c) { c.cinematic = 0; });
    auto observer = loggedIn(world.context, world.db, 94, "Cineobserver", body);
    const viewerGuid = viewer.session.character.state.guid;
    const observerGuid = observer.session.character.state.guid;
    assert(!map.knownTo(viewerGuid).canFind(firstRock.guid) && map.knownTo(viewerGuid).canFind(camera.guid));
    observer.write(Opcode.CMSG_NEXT_CINEMATIC_CAMERA, []);
    assert(!map.knownTo(observerGuid).canFind(firstRock.guid), "no cinematic was offered to the observer");

    viewer.write(Opcode.CMSG_NEXT_CINEMATIC_CAMERA, []);
    assert(viewer.read().canFind!(p => p.opcode == Opcode.SMSG_UPDATE_OBJECT || p.opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT));
    assert(map.knownTo(viewerGuid).canFind(firstRock.guid) && !map.knownTo(observerGuid).canFind(firstRock.guid));
    assert(viewer.session.character.state.position == body, "the camera never moves the player's body");
    viewer.write(Opcode.CMSG_COMPLETE_CINEMATIC, []);
    assert(!map.knownTo(viewerGuid).canFind(firstRock.guid) && map.knownTo(viewerGuid).canFind(camera.guid));

    viewer.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(camera.guid));
    const trigger = viewer.read().canFind!(p => p.opcode == Opcode.SMSG_TRIGGER_CINEMATIC
        && p.body_.length == uint.sizeof && ByteReader(p.body_).read!uint == sequence);
    assert(trigger, "the camera object's real use packet starts its sequence");
    viewer.write(Opcode.CMSG_NEXT_CINEMATIC_CAMERA, []);
    world.now += track[$ - 1].ms.msecs;
    world.context.update(world.now);
    assert(map.knownTo(viewerGuid).canFind(lastRock.guid), "objects are streamed at the end of the native track");
    world.now += 10.seconds;
    world.context.update(world.now);
    assert(!map.knownTo(viewerGuid).canFind(lastRock.guid) && map.knownTo(viewerGuid).canFind(camera.guid));
}
