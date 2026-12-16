/// 3.3.5a's two siege battlegrounds, on the real data.
module dmangos.world.tests.wrathsieges;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import core.time : Duration, minutes, msecs, seconds;
import std.format : format;
import std.typecons : Yes;

import dmangos.world.character : Character;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.instances.battleground;
import dmangos.world.instances.bgqueue : BattlegroundEntry, BattlegroundStatus, BattlegroundType;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.session.packets : ClientTeleportAck;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
import dmangos.world.tests.testclient : TestClient;

/// One player of each side in a battle of `type`.
struct Siege
{
    RealWorld w;
    Battleground copy;
    TestClient[2] client;

    static Siege make(BattlegroundType type, uint instance)
    {
        Siege s;
        s.w = RealWorld.make(20_261_217, true);
        s.copy = s.w.context.battlegrounds.open(instance, type);
        s.copy.testing = true;
        foreach (ubyte side; 0 .. 2)
        {
            s.client[side] = s.w.character(700 + side, side ? "Hordling" : "Allied", 1, 80, [], side ? 2 : 1);
            s.who(side).battlefield.enterBattleground(BattlegroundEntry(true, instance, side, type));
            s.client[side].write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            s.who(side).gmSession.godModeCheat = true;
            s.settle(side);
            assert(s.who(side).currentMap is s.map, "in the battle");
        }
        return s;
    }

    Character who(ubyte side) { return client[side].session.character; }

    Map map() { return w.context.map(copy.mapId, copy.instance); }

    ulong guid(ubyte side) { return who(side).state.guid; }

    /// The client confirms a teleport within the map.
    void settle(ubyte side)
    {
        client[side].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(guid(side), 0, 0));
        client[side].read();
    }

    void run(Duration time, Duration step = 500.msecs)
    {
        for (auto left = time; left > Duration.zero; left -= step)
        {
            w.now += step;
            w.context.update(w.now);
            foreach (ubyte side; 0 .. 2)
                settle(side);
        }
    }

    void move(ubyte side, Position at)
    {
        who(side).travel.teleportTo(copy.mapId, at, null, copy.instance, Yes.checked);
        settle(side);
        run(1.seconds);
    }

    GameObject object(uint entry)
    {
        return object(entry, Position.init);
    }

    /// The nearest of `entry` to `at`.
    GameObject object(uint entry, Position at)
    {
        GameObject found;
        float near = float.max;
        map.forEachObject((MapObject o) {
            auto go = cast(GameObject) o;
            if (go is null || go.spawn.entry != entry)
                return;
            const d = (go.position.x - at.x) ^^ 2 + (go.position.y - at.y) ^^ 2;
            if (d < near)
            {
                near = d;
                found = go;
            }
        });
        return found;
    }

    Creature[] creatures(uint entry)
    {
        Creature[] found;
        map.forEachObject((MapObject o) {
            auto c = cast(Creature) o;
            if (c !is null && c.template_.entry == entry)
                found ~= c;
        });
        return found;
    }

    /// `side`'s player beside the object of `entry`, using it.
    void use(ubyte side, uint entry, Position near)
    {
        move(side, near);
        auto go = object(entry, near);
        assert(go !is null, format!"no object %s"(entry));
        who(side).objects.use(go);
        settle(side);
    }

    void happen(uint event, ubyte side)
    {
        w.context.scriptedEvent(event, map, guid(side), guid(side));
    }

    float distance(ubyte side, Position at)
    {
        import std.math : sqrt;

        const p = who(side).state.position;
        return sqrt((p.x - at.x) ^^ 2 + (p.y - at.y) ^^ 2);
    }
}

/// The Strand: the ships land, the gates fall, a graveyard and the relic are taken; the sides change places and the
/// second fails.
unittest
{
    import dmangos.world.instances.strand;
    import dmangos.world.objects.updatefields : GAMEOBJECT_FLAGS, UNIT_FIELD_FACTIONTEMPLATE, UNIT_FIELD_FLAGS;

    if (!haveRealData())
        return;
    auto s = Siege.make(BattlegroundType.strandOfTheAncients, 960);
    auto rules = cast(StrandRules) s.copy.rules;
    const ubyte attacker = rules.attackers, defender = opposite(rules.attackers);
    assert(s.distance(defender, keep) < 5, "the defenders gather in the keep");
    assert(s.distance(attacker, decks[0]) < 5 || s.distance(attacker, decks[1]) < 5, "the attackers on a ship");
    assert(s.object(goShips[attacker][0]) !is null && s.object(goShips[attacker][1]) !is null);
    while (s.copy.status != BattlegroundStatus.inProgress)
        s.run(1.seconds);
    auto ship = s.object(goShips[attacker][0]);
    s.run(2.seconds);
    assert(ship.position.x < 1700, format!"the ship has landed: %s"(ship.position));
    assert(s.distance(attacker, landing) < 60, format!"and the attackers: %s"(s.who(attacker).state.position));
    const minutes_ = s.copy.worldStates[stateMinutes], gateState = s.copy.worldStates[gates[Gate.green].state];
    assert(minutes_ == 9 && gateState == GateState.whole && s.copy.worldStates[attackStates[attacker]] == 1);

    const right = Position(1396, -285, 33);
    s.move(attacker, right);
    auto demolisher = s.creatures(npcDemolisher);
    assert(demolisher.length >= 4 && demolisher[0].values.get!UNIT_FIELD_FACTIONTEMPLATE == siegeFactions[attacker]);
    assert(s.creatures(npcCannon)[0].values.get!UNIT_FIELD_FACTIONTEMPLATE == siegeFactions[defender]);
    const flag = yards[Yard.right].flags[defender];
    s.use(attacker, flag, right);
    assert(s.copy.graveyardTeams[1347] == (defender ? teamHordeLink : teamAllianceLink), "the gates stand before it");

    s.happen(gates[Gate.blue].damagedEvent, attacker);
    assert(s.copy.worldStates[gates[Gate.blue].state] == GateState.damaged);
    s.happen(gates[Gate.blue].destroyedEvent, attacker);
    assert(s.copy.worldStates[gates[Gate.blue].state] == GateState.destroyed);
    assert(s.copy.members[s.guid(attacker)].extra[scoreGates] == 1 && s.copy.members[s.guid(attacker)].bonusHonor > 0);
    s.use(attacker, flag, right);
    assert(s.copy.graveyardTeams[1347] == (attacker ? teamHordeLink : teamAllianceLink), "the graveyard is taken");
    s.run(1.seconds);
    assert(s.object(yards[Yard.right].flags[attacker]) !is null && s.object(flag) is null, "its flag changes");
    s.move(attacker, Position(1360, -322, 35));
    assert(s.creatures(npcRigger).length == 1 && s.creatures(npcDemolisher).length >= 2, "the goblin's shop opens");

    // A defender through the green gate's portal, behind the gate.
    s.use(defender, goPortal, Position(1414, 106, 28));
    assert(s.distance(defender, gates[Gate.green].behind) < 5, format!"%s"(s.who(defender).state.position));

    s.happen(eventRelic, attacker);
    assert(rules.round == 0, "the way to the relic is shut");
    foreach (g; [Gate.purple, Gate.yellow, Gate.ancient])
        s.happen(gates[g].destroyedEvent, attacker);
    s.happen(eventRelic, defender);
    assert(rules.round == 0, "a defender takes no relic");
    s.happen(eventRelic, attacker);
    assert(rules.round == 1 && rules.resting && rules.attackers == defender, "the sides change places");
    assert(rules.times[0] < 2.minutes);
    s.run(2.seconds);
    assert(s.distance(attacker, keep) < 5 && s.distance(defender, landing) < 5, "each in the other's place");
    assert(s.copy.worldStates[gates[Gate.blue].state] == GateState.whole);
    s.run(rules.times[0] + breakLength + 5.seconds, 1.seconds);
    assert(s.copy.status == BattlegroundStatus.waitLeave, "the second round is no longer than the first");
    assert(strandWinner(rules.times, rules.firstAttackers) == Battleground.winnerOf(sideOf(attacker)));
}

/// The Isle: flags contested, held and defended; what the bases give; a keep opened and its commander killed.
unittest
{
    import dmangos.world.instances.isleofconquest;
    import dmangos.world.objects.buildings : BuildingState;

    if (!haveRealData())
        return;
    auto s = Siege.make(BattlegroundType.isleOfConquest, 961);
    auto rules = cast(IsleRules) s.copy.rules;
    enum ubyte alliance = 0, horde = 1;
    while (s.copy.status != BattlegroundStatus.inProgress)
        s.run(1.seconds);
    s.run(sortieTime + 2.seconds);
    assert(s.copy.worldStates[stateReinforcements[alliance]] == reinforcementsAtStart);
    const front = Position(400, -833, 48);
    s.move(horde, front);
    auto gate = s.object(keepGates[alliance][0].entry);
    assert(gate !is null && gate.buildingState == BuildingState.damaged, "the gates are shut after the sortie");

    const docks = Position(726, -360, 18);
    s.use(alliance, nodes[Node.docks].flags[NodeState.neutral], docks);
    assert(rules.node[Node.docks] == NodeState.contestedAlliance);
    s.run(contestedTime + 1.seconds);
    assert(rules.node[Node.docks] == NodeState.heldAlliance && s.copy.graveyardTeams[1480] == teamAllianceLink);
    assert(s.creatures(npcGlaiveThrowers[alliance]).length == 2 && s.creatures(npcCatapult).length == 4);
    s.use(horde, nodes[Node.docks].flags[NodeState.heldAlliance], docks);
    assert(rules.node[Node.docks] == NodeState.contestedHorde && s.copy.graveyardTeams[1480] == teamInvalidLink);
    s.use(alliance, nodes[Node.docks].flags[NodeState.contestedHorde], docks);
    assert(rules.node[Node.docks] == NodeState.heldAlliance, "taken back");
    assert(s.copy.members[s.guid(alliance)].extra[0 .. 2] == [1, 1], "one assaulted, one defended");

    // a driver in armour makes the vehicle stronger by it, an unarmed one does not
    {
        import std.conv : text;
        import dmangos.world.character.itempos : itemPos;
        import dmangos.world.core.defines : inventorySlotBag0;
        import dmangos.world.vehicles.vehicle : averageItemLevel, boardVehicle, dismissFromVehicle;

        auto engine = s.creatures(npcCatapult)[0];
        auto driver = s.who(alliance);
        s.move(alliance, engine.position);
        const own = engine.values.maxHealth;
        assert(boardVehicle(driver, engine, 0) && engine.values.maxHealth == own);
        dismissFromVehicle(driver);
        static immutable uint[2][] gear = [[0, 49_986], [1, 49_989], [2, 50_059], [5, 50_015], [6, 49_891],
            [8, 49_960], [9, 50_021], [10, 49_949], [11, 49_949], [12, 49_686], [13, 49_686], [14, 47_545],
            [15, 49_919]];
        foreach (g; gear)
            driver.state.inventory.equipNew(itemPos(inventorySlotBag0, cast(ubyte) g[0]), g[1]);
        const over = cast(int) averageItemLevel(driver) - 205;
        assert(over == 26);
        s.move(alliance, engine.position);
        assert(boardVehicle(driver, engine, 0));
        const grown = engine.values.maxHealth, expected = own * (100 + over) / 100;
        assert(grown + 1 >= expected && grown <= expected + 1 && engine.values.health == grown,
            text(own, " grew to ", grown, ", ", engine.values.health, " of it left"));
        dismissFromVehicle(driver);
    }

    const hangar = Position(807, -1000, 133);
    s.use(alliance, nodes[Node.hangar].flags[NodeState.neutral], hangar);
    s.run(contestedTime + 2.seconds);
    s.use(alliance, goHangarPortals[alliance], Position(827, -994, 135));
    s.run(1.seconds);
    assert(s.who(alliance).state.movement.transportGuid != 0, "aboard the gunship");

    const refinery = Position(1269, -400, 38);
    s.use(horde, nodes[Node.refinery].flags[NodeState.neutral], refinery);
    s.run(contestedTime + holdingTime + 2.seconds);
    assert(s.copy.worldStates[stateReinforcements[horde]] > reinforcementsAtStart, "the refinery gives");
    assert(s.who(horde).battlegroundHasAura(spellHoldings[0]) && !s.who(alliance).battlegroundHasAura(spellHoldings[0]));

    s.happen(keepGates[horde][0].event, alliance);
    assert(s.copy.worldStates[keepGates[horde][0].stateBroken] == 1);
    s.move(horde, Position(1260, -765, 49));
    assert(s.creatures(npcCommanders[horde]).length == 1, "the way to Agmar is open");
    rules.creatureKilled(s.copy, npcCommanders[horde], s.guid(alliance));
    assert(s.copy.status == BattlegroundStatus.waitLeave, "his death ends it");
}
