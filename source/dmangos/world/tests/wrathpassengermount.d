/// The build 12340 passenger mount interaction, with its normal group, ride and eject packets.
module dmangos.world.tests.wrathpassengermount;

version (unittest):
version (ClientWotlk):

unittest
{
    import core.time : seconds;
    import std.algorithm.searching : canFind;
    import std.typecons : Yes;
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.group : ClientGroupName;
    import dmangos.protocol.movement : ClientMove, ClientSwitchSeat;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, realData;
    import dmangos.world.tests.testclient : TestPlayerRelay;

    if (!haveRealData())
        return;

    enum uint chopper = 60_424, mammoth = 61_469, ride = 46_598, clickFlag = 0x0200_0000;
    const at = Position(-8835, 615, 93);
    auto party = new Scene(0, at, [classWarrior, classWarrior, classWarrior, classWarrior], 80);
    auto driver = party.heroes[0].session.character;
    const vehicle = driver.state.guid;
    void mount(uint spell, uint record)
    {
        party.heroes[0].read();
        const info = realData().spells.spell(spell);
        assert(info !is null);
        const result = driver.spells.castSpell(info, SpellTargets(TargetFlags.self, vehicle), Yes.triggered, 0);
        assert(result == SpellCastResult.ok);
        bool announced;
        foreach (p; party.heroes[0].read())
            if (p.opcode == Opcode.SMSG_PLAYER_VEHICLE_DATA)
            {
                auto body_ = ByteReader(p.body_);
                announced |= body_.readPackedGuid() == vehicle && body_.read!uint == record && body_.remaining == 0;
            }
        assert(announced, "the driver did not receive its mount's vehicle record");
        assert(party.runUntil(() => driver.state.motionForOthers(0).vehicleId == record, 6.seconds));
        assert(driver.state.values.npcFlags & clickFlag);
    }
    void board(size_t k)
    {
        party.heroes[k].write(Opcode.CMSG_PLAYER_VEHICLE_ENTER, ClientGuid(vehicle));
    }
    bool aboard(size_t k)
    {
        return party.hero(k).movement.transportGuid == vehicle;
    }

    mount(chopper, 318);
    board(3);
    assert(!aboard(3), "an unrelated player boarded the chopper");
    foreach (k; 1 .. 3)
    {
        party.heroes[0].write(Opcode.CMSG_GROUP_INVITE, ClientGroupName(party.hero(k).name));
        party.heroes[k].read();
        party.heroes[k].write(Opcode.CMSG_GROUP_ACCEPT, null);
    }
    party.placeHero(1, Position(at.x + 15, at.y, at.z));
    board(1);
    assert(!aboard(1), "a distant group member boarded the chopper");
    party.placeHero(1, Position(at.x + 2, at.y, at.z));
    party.heroes[1].read();
    board(1);
    assert(aboard(1) && party.hero(1).movement.transportSeat == 1);
    assert(driver.state.auras.find(ride, party.hero(1).guid) !is null);
    assert(party.heroes[1].read().canFind!(p => p.opcode == Opcode.SMSG_MONSTER_MOVE_TRANSPORT));
    assert(!(driver.state.values.npcFlags & clickFlag));
    board(2);
    assert(!aboard(2) && aboard(1), "a full chopper changed riders");

    auto movement = driver.state.movement;
    const before = party.hero(1).position;
    movement.position.x += 3;
    party.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(vehicle, movement));
    assert(party.hero(1).position.x == before.x + 3 && aboard(1));
    party.heroes[1].write(Opcode.CMSG_REQUEST_VEHICLE_EXIT, null);
    assert(!aboard(1) && driver.state.auras.find(ride, party.hero(1).guid) is null);
    assert(driver.state.values.npcFlags & clickFlag);
    board(2);
    assert(aboard(2));
    party.heroes[0].write(Opcode.CMSG_EJECT_PASSENGER, ClientGuid(party.hero(2).guid));
    assert(!aboard(2));

    party.heroes[0].write(Opcode.CMSG_CANCEL_MOUNT_AURA, null);
    mount(mammoth, 315);
    board(1);
    assert(aboard(1) && party.hero(1).movement.transportSeat == 0);
    party.heroes[1].write(Opcode.CMSG_REQUEST_VEHICLE_SWITCH_SEAT, ClientSwitchSeat(vehicle, 1));
    assert(party.hero(1).movement.transportSeat == 1);
    board(2);
    assert(aboard(2) && party.hero(2).movement.transportSeat == 0);
    party.heroes[0].write(Opcode.CMSG_CANCEL_MOUNT_AURA, null);
    assert(!aboard(1) && !aboard(2) && driver.state.motionForOthers(0).vehicleId == 0);

    mount(chopper, 318);
    board(1);
    assert(aboard(1));
    auto worker = RealWorld.make();
    worker.context.database = party.w.db;
    auto relay = new TestPlayerRelay(party.w.context, worker.context);
    assert(driver.migrateTo(worker.context.nodeId));
    assert(!aboard(1), "the rider remained attached to a mount on another worker");
    auto moved = relay.remote.character.state;
    assert(moved.guid == vehicle && moved.motionForOthers(0).vehicleId == 318,
        "the handoff lost the owner's chopper");
    assert(moved.auras.find(ride, party.hero(1).guid) is null && (moved.values.npcFlags & clickFlag),
        "the mount arrived with a stale passenger seat");
}
