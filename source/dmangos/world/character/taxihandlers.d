/**
 * Flight masters: the client's taxi requests, starting a flight, and the flight itself.
 *
 * A flight master's node becomes known the first time the player talks to it; afterwards it shows
 * the known nodes. A flight to one of them (directly, or over several legs) costs its price (10%
 * less at honored with the master's faction): the player mounts its node's flying mount and flies
 * the path at 32 yards a second, as `SMSG_MONSTER_MOVE` shows everyone, while the server follows
 * it to keep its place on the map; at the end it lands at the destination node.
 *
 * A flight is saved as it goes (`characters.taxi_path`, CMaNGOS's format: the path point ahead and the path):
 * logged out in flight, or after a crash, the character comes back at that point of the path and flies the
 * rest of the leg it was on, unpaid, landing at that leg's end (`resumeSavedFlight`).
 */
module dmangos.world.character.taxihandlers;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.taxi : ClientActivateTaxi, ClientActivateTaxiExpress;

import dmangos.world.creatures.creature : Npc;
import dmangos.world.core.map : MapObject;
import dmangos.world.core.money : Copper;
import dmangos.protocol.taxi : activateTaxiReply, newTaxiPath, showTaxiNodes, taxiNodeStatus;
import dmangos.protocol.updatefields : shapeshiftFormByte, shapeshiftFormField;

/// See the module documentation.
/// The NPC a map object stands for (`WorldContext.npcFor`).
private alias NpcLookup = Npc delegate(MapObject);

final class Taxi
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.character.roles : peer, ConnectedPlayer;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.world.spells.casting : SpellCastResult;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Melee melee;
        NpcServices npcs;
        Pets pets;
        PvP pvp;
        Reputations reputations;
        Spells spells;
        Trading trading;
        Travel travel;
    }

    private WorldEnvironment env;

    private NpcLookup npcFor;

    /// 2.4.3: where the flight into the Soulgrinder's vision ends, and the shape of its guide the player has till then.
    enum uint visionNode = 158, asVisionGuide = 36_573;

    /// Told of each flight's end, with its last node (the quests that are a flight).
    package void delegate(uint node) landed;

    ///
    this(Character me, WorldEnvironment env, NpcLookup npcFor)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.npcFor = npcFor;
    }

    import dmangos.world.core.money : Copper;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info, warning;
    import dmangos.vmap.math : Vector3;
    import dmangos.world.creatures.creature : chooseDisplay, Npc;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.protocol.movement : monsterMove;
    import dmangos.world.objects.spline : MoveSpline, SplineFlags;
    import dmangos.world.character.taxi;
    import dmangos.protocol.updatefields;

    package MoveSpline taxiSpline; // the flight under way
    TaxiFlight taxiFlight;       // what it flies: its points come after the spline's first (where it began)
    uint taxiDestination;        // its last node; 0: not flying
    int taxiRelocate;            // until the map hears of the position again
    int taxiSavedPoint = -1;     // the spline point `player.data.taxiPath` was last written for

    /// Whether the player is on a flight.
    package(dmangos.world) @property bool flying() const
    {
        return taxiDestination != 0;
    }

    /// The node a flight master stands at, for this player's team; 0 if none.
    uint taxiNodeOf(const Npc npc)
    {
        return nearestTaxiNode(env.clientData, npc.position, me.map.id, env.clientData.teamForRace(me.state.race));
    }

    /// The client asks whether the master's node is known (for the flight master's icon).
    @Handles(Opcode.CMSG_TAXINODE_STATUS_QUERY, WorldState.inWorld)
    void handleTaxiNodeStatusQuery(const ClientGuid request)
    {
        auto npc = npcFor(me.map.findObject(request.guid));
        if (npc is null)
            return;
        const node = taxiNodeOf(npc);
        if (node == 0)
            return;
        me.deliver(taxiNodeStatus(request.guid, knowsNode(me.state.data.taxiMask, node)));
    }

    /// The flight node `node` known (a flight master's; a boost's, `dmangos.world.gm.boost`); false if it was.
    package(dmangos.world) bool learnFlightNode(uint node)
    {
        return learnNode(me.state.data.taxiMask, node);
    }

    /// The player talks to a flight master: a new node learned, or the map of the known ones.
    @Handles(Opcode.CMSG_TAXIQUERYAVAILABLENODES, WorldState.inWorld)
    void handleTaxiQueryAvailableNodes(const ClientGuid request)
    {
        auto npc = npcs.interactable(request.guid, NpcFlag.flightMaster);
        if (npc is null)
            return;
        const node = taxiNodeOf(npc);
        if (node == 0)
            return;
        // A node not known yet: learned, and the client told.
        if (learnFlightNode(node))
        {
            me.deliver(newTaxiPath());
            me.deliver(taxiNodeStatus(request.guid, known: true));
            info!"%s: '%s' learned flight node %s"(me.remoteAddress, me.state.name, node);
            return;
        }
        // The map of the known nodes.
        me.deliver(showTaxiNodes(request.guid, node, me.state.data.taxiMask));
    }

    /// Tells the client whether its flight starts, or why not (`SMSG_ACTIVATETAXIREPLY`).
    void sendTaxiReply(TaxiReply reply)
    {
        me.deliver(activateTaxiReply(cast(uint) reply));
    }

    /// The client asks for a flight to a node.
    @Handles(Opcode.CMSG_ACTIVATETAXI, WorldState.inWorld)
    void handleActivateTaxi(const ClientActivateTaxi request)
    {
        const guid = request.flightMaster;
        const uint[2] nodes = request.nodes;
        auto npc = npcs.interactable(guid, NpcFlag.flightMaster);
        if (npc is null)
            return;
        if (!knowsNode(me.state.data.taxiMask, nodes[0]) || !knowsNode(me.state.data.taxiMask, nodes[1]))
            return sendTaxiReply(TaxiReply.notVisited);
        activateTaxiPathTo(nodes[], npc);
    }

    /// The client asks for a flight over several nodes.
    @Handles(Opcode.CMSG_ACTIVATETAXIEXPRESS, WorldState.inWorld)
    void handleActivateTaxiExpress(const ClientActivateTaxiExpress request)
    {
        const guid = request.flightMaster;
        const count = request.nodes.length;
        auto npc = npcs.interactable(guid, NpcFlag.flightMaster);
        if (npc is null || count > 64)
            return;
        uint[] nodes;
        foreach (node; request.nodes)
        {
            if (!knowsNode(me.state.data.taxiMask, node))
                return sendTaxiReply(TaxiReply.notVisited);
            nodes ~= node;
        }
        activateTaxiPathTo(nodes, npc);
    }

    /// The client's word that the flight's spline ended; the server follows its own.
    @Handles(Opcode.CMSG_MOVE_SPLINE_DONE, WorldState.inWorld)
    void handleMoveSplineDone()
    {
    }

    /// Starts a flight along `nodes` from a flight master: checks, payment, and take-off.
    void activateTaxiPathTo(const(uint)[] nodes, Npc npc)
    {
        enum float interactionDistance = 5;
        if (nodes.length < 2 || flying)
            return;
        if (character.loggingOut || melee.inCombat)
            return sendTaxiReply(TaxiReply.playerBusy);
        if (me.state.values.get!UNIT_FIELD_MOUNTDISPLAYID)
            return sendTaxiReply(TaxiReply.alreadyMounted);
        // No flying in a shapeshift form, except the warrior's stances, Shadowform and Stealth.
        enum ubyte battleStance = 17, defensiveStance = 18, berserkerStance = 19, shadow = 28, stealth = 30;
        const form = me.state.values.getByte!(shapeshiftFormField)(shapeshiftFormByte);
        if (form && form != battleStance && form != defensiveStance && form != berserkerStance && form != shadow
            && form != stealth)
            return sendTaxiReply(TaxiReply.shapeshifted);
        if (spells.generic.active)
            return sendTaxiReply(TaxiReply.playerBusy);
        const start = env.clientData.taxiNodes.lookup(nodes[0]);
        if (start is null)
            return sendTaxiReply(TaxiReply.noSuchPath);
        // The first node is the flight master's own: within 10 yards of it (every flight master in the world
        // database stands within 7.1 yards of its node). The player is within reach of the flight master already.
        const at = npc.position;
        if (start.mapId != me.map.id || (start.x - at.x) ^^ 2 + (start.y - at.y) ^^ 2 + (start.z - at.z) ^^ 2
            > (2 * interactionDistance) ^^ 2)
            return sendTaxiReply(TaxiReply.tooFarAway);
        TaxiFlight flight;
        if (!planFlight(env.clientData, nodes, reputations.reputationPriceDiscount(npc.npcValues.factionTemplate),
                flight))
            return sendTaxiReply(TaxiReply.unspecified);
        // The mount: the first node's, for the player's team.
        const mountCreature = taxiMountCreature(start, env.clientData.teamForRace(me.state.race));
        const mountTemplate = mountCreature in env.worldData.creatureTemplates;
        const display = mountTemplate is null ? 0 : chooseDisplay(*mountTemplate, me.map.random);
        if (!display)
            return sendTaxiReply(TaxiReply.unspecified);
        if (!me.state.canAfford(Copper(flight.cost)))
            return sendTaxiReply(TaxiReply.notEnoughMoney);

        melee.stop(No.clientInitiated);
        trading.cancelTrade(Yes.tellMe);
        me.state.pay(Copper(flight.cost));
        sendTaxiReply(TaxiReply.ok);
        takeOff(flight, display);
        info!"%s: '%s' flies from node %s to %s (%s copper, %s ms)"(me.remoteAddress, me.state.name, flight.from,
            flight.to, flight.cost, taxiSpline.duration);
    }

    /**
     * A spell's flight (`SPELL_EFFECT_SEND_TAXI`, CMaNGOS's `ActivateTaxiPathTo(pathId, spellId)`): along taxi path
     * `pathId`, free, on its first node's mount for the player's team (none if it has none). The player is near its
     * first node, if that node has a place (CMaNGOS's bound: a squared distance of 1000, about 31.6 yards); the mount
     * and a shapeshift it may not fly in come off, its cast and its fight stop.
     */
    package(dmangos.world) bool flyTaxiPath(uint pathId)
    {
        import dmangos.world.spells.auras : AuraType;

        const entry = env.clientData.taxiPaths.lookup(pathId);
        if (entry is null || flying || me.state is null)
            return false;
        if (character.loggingOut || melee.inCombat)
        {
            sendTaxiReply(TaxiReply.playerBusy);
            return false;
        }
        const start = env.clientData.taxiNodes.lookup(entry.from);
        if (start is null)
        {
            sendTaxiReply(TaxiReply.noSuchPath);
            return false;
        }
        const at = me.state.position;
        if ((start.x != 0 || start.y != 0 || start.z != 0) && (start.mapId != me.map.id
                || (start.x - at.x) ^^ 2 + (start.y - at.y) ^^ 2 + (start.z - at.z) ^^ 2 > 1000))
        {
            sendTaxiReply(TaxiReply.tooFarAway);
            return false;
        }
        TaxiFlight flight;
        if (!planFlight(env.clientData, [entry.from, entry.to], 0, flight))
        {
            sendTaxiReply(TaxiReply.unspecified);
            return false;
        }
        enum ubyte battleStance = 17, defensiveStance = 18, berserkerStance = 19, shadow = 28, stealth = 30;
        const form = me.state.values.getByte!(shapeshiftFormField)(shapeshiftFormByte);
        const keepsForm = !form || form == battleStance || form == defensiveStance || form == berserkerStance
            || form == shadow || form == stealth;
        foreach (aura; me.state.auras.list.dup)
            if (aura.has(AuraType.mounted) || (!keepsForm && aura.has(AuraType.modShapeshift)))
                auras.removeAura(aura);
        if (me.state is null)
            return false;
        spells.interruptCast(SpellCastResult.interrupted);
        const mountCreature = taxiMountCreature(start, env.clientData.teamForRace(me.state.race));
        const mountTemplate = mountCreature in env.worldData.creatureTemplates;
        const display = mountTemplate is null ? 0 : chooseDisplay(*mountTemplate, me.map.random);
        melee.stop(No.clientInitiated);
        trading.cancelTrade(Yes.tellMe);
        sendTaxiReply(TaxiReply.ok);
        takeOff(flight, display);
        info!"%s: '%s' flies by a spell along path %s from node %s to %s (%s ms)"(me.remoteAddress, me.state.name,
            pathId, flight.from, flight.to, taxiSpline.duration);
        return true;
    }

    /// Mounted on `display`, flagged, along `flight` from where the player is.
    private void takeOff(ref TaxiFlight flight, uint display)
    {
        import dmangos.world.creatures.pet : PetSlot;

        // The pet stays behind until the landing (`Player::Mount` without an aura: `UnsummonPetTemporaryIfAny`).
        if (pets.ownPet !is null)
            pets.unsummon(PetSlot.current);
        const at = me.state.position;
        me.state.values.set!UNIT_FIELD_MOUNTDISPLAYID(display);
        me.state.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.taxiFlight);
        me.flushPlayerChanges();
        Vector3[] path = [Vector3(at.x, at.y, at.z)] ~ flight.points;
        taxiSpline = MoveSpline(path, SplineFlags.flying, flightSpeed, ++taxiSplineId);
        taxiFlight = flight;
        taxiDestination = flight.to;
        taxiRelocate = 0;
        taxiSavedPoint = -1;
        noteFlightPoint();
        me.map.sendToWatchers(character, monsterMove(me.state.guid, taxiSpline), Yes.includeSelf);
    }

    // `player.data.taxiPath`, what a save writes, follows the flight: the path point ahead of the player.
    private void noteFlightPoint()
    {
        const segment = taxiSpline.currentPathIndex; // spline point `segment` is `taxiFlight.points[segment - 1]`
        if (segment == taxiSavedPoint)
            return;
        taxiSavedPoint = segment;
        me.state.data.taxiPath = taxiPathText(resumePoint(env.clientData, taxiFlight, segment));
    }

    /**
     * At login: a flight saved under way (`characters.taxi_path`) goes on from where it was saved, along the
     * rest of its leg, mounted as from the leg's first node. The character was put at that point when it was
     * saved; an older format's single node puts it there instead, and anything unreadable home.
     */
    void resumeSavedFlight()
    {
        PathPoint at;
        uint node;
        const text = me.state.data.taxiPath;
        const saved = readTaxiPath(text, at, node);
        me.state.data.taxiPath = null;
        final switch (saved)
        {
        case SavedFlight.none:
            return;
        case SavedFlight.node:
            if (const n = env.clientData.taxiNodes.lookup(node))
            {
                travel.teleportTo(n.mapId, Position(n.x, n.y, n.z, me.state.position.orientation));
                return;
            }
            goto case SavedFlight.invalid;
        case SavedFlight.invalid:
            warning!"'%s': flight '%s' not understood; sent home"(me.state.name, text);
            return teleportHome();
        case SavedFlight.flight:
            TaxiFlight flight;
            const path = env.clientData.taxiPaths.lookup(at.path);
            if (!resumeFlight(env.clientData, at, flight) || flight.mapId != me.map.id)
            {
                warning!"'%s': flight on path %s from point %s cannot go on; sent home"(me.state.name, at.path,
                    at.index);
                return teleportHome();
            }
            const mountCreature = taxiMountCreature(env.clientData.taxiNodes.lookup(path.from),
                env.clientData.teamForRace(me.state.race));
            const mountTemplate = mountCreature in env.worldData.creatureTemplates;
            const display = mountTemplate is null ? 0 : chooseDisplay(*mountTemplate, me.map.random);
            if (!display)
                return teleportHome();
            // From the saved point itself (where the character is), not from a step before it.
            const start = flight.points[0];
            me.state.movement.position = Position(start.x, start.y, start.z, me.state.position.orientation);
            flight.points = flight.points[1 .. $];
            flight.pathPoints = flight.pathPoints[1 .. $];
            takeOff(flight, display);
            info!"%s: '%s' flies on along path %s from point %s to node %s (%s ms)"(me.remoteAddress, me.state.name,
                at.path, at.index, flight.to, taxiSpline.duration);
        }
    }

    // Home: the hearthstone's place.
    private void teleportHome()
    {
        const home = me.state.data.homeBind;
        travel.teleportTo(home.map, Position(home.x, home.y, home.z, me.state.position.orientation));
    }

    private uint taxiSplineId;

    /// The flight goes on: the server follows the spline; at its end the player lands.
    void update(int ms)
    {
        if (!flying)
            return;
        taxiSpline.update(ms);
        me.state.movement.position = taxiSpline.position();
        noteFlightPoint();
        taxiRelocate -= ms;
        if (taxiRelocate <= 0)
        {
            taxiRelocate = 1000;
            me.map.relocated(character);
        }
        if (taxiSpline.finalized)
            landTaxi();
    }

    /// The flight ends: unmounted, unflagged, at the destination node.
    void landTaxi()
    {
        const arrivedAt = taxiDestination;
        const destination = env.clientData.taxiNodes.lookup(arrivedAt);
        taxiDestination = 0;
        me.state.data.taxiPath = null;
        me.state.values.set!UNIT_FIELD_MOUNTDISPLAYID(0u);
        me.state.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.taxiFlight);
        me.flushPlayerChanges();
        pvp.pvpArrived();
        if (destination !is null)
            travel.teleportTo(me.map.id, Position(destination.x, destination.y, destination.z, me.state.position.orientation));
        pets.onArrival(); // the pet comes back (`Player::Unmount`: `ResummonPetTemporaryUnSummonedIfAny`)
        if (arrivedAt == visionNode)
            if (auto shape = me.state.auras.find(asVisionGuide))
                auras.removeAura(shape);
        if (destination !is null && landed !is null)
            landed(arrivedAt);
    }

    /**
     * Leaving the world in flight: saved at the path point ahead with `taxi_path` (CMaNGOS puts the character
     * there when it loads it), unmounted; the next login flies on (`resumeSavedFlight`).
     */
    package void onLeave()
    {
        if (!flying)
            return;
        PathPoint at;
        uint node;
        if (readTaxiPath(me.state.data.taxiPath, at, node) == SavedFlight.flight)
            foreach (point; env.clientData.taxiPathPoints.get(at.path, null))
                if (point.index == at.index)
                    me.state.movement.position = Position(point.x, point.y, point.z, me.state.position.orientation);
        taxiDestination = 0;
        me.state.values.set!UNIT_FIELD_MOUNTDISPLAYID(0u);
        me.state.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.taxiFlight);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * The first talk with a flight master learns its node; then it shows the known ones. A flight to
 * a known node costs its price, mounts and flags the player, and moves it along the path, landing
 * it at the destination; an unknown node is refused.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : taxiNodesFormat, taxiPathFormat, taxiPathNodeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.taxi : knowsNode, learnNode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // Node 2 by the trainer, node 5 320 yards east; the mount is the innkeeper's model.
    // Node 6, 20 yards from the flight master: another's.
    context.editClientData.taxiNodes = typeof(context.editClientData.taxiNodes).parse(buildDbc(taxiNodesFormat,
        [taxiNodeRow(2, -8949, -132, 83.5f, creatureInnkeeper, creatureInnkeeper),
         taxiNodeRow(5, -8629, -132, 83.5f, creatureInnkeeper, creatureInnkeeper),
         taxiNodeRow(6, -8929, -132, 83.5f, creatureInnkeeper, creatureInnkeeper)]), "TaxiNodes.dbc");
    context.editClientData.taxiPaths = typeof(context.editClientData.taxiPaths).parse(buildDbc(taxiPathFormat,
        [[10u, 2, 5, 120], [11u, 6, 5, 100]]), "TaxiPath.dbc");
    context.editClientData.taxiPathNodes = typeof(context.editClientData.taxiPathNodes).parse(buildDbc(taxiPathNodeFormat,
        [taxiPathNodeRow(1, 10, 0, -8949, -132, 100),
         taxiPathNodeRow(2, 10, 1, -8629, -132, 100),
         taxiPathNodeRow(3, 11, 0, -8929, -132, 100),
         taxiPathNodeRow(4, 11, 1, -8629, -132, 100)]),
        "TaxiPathNode.dbc");
    context.editClientData.buildIndexes();

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    me.receive(Copper(500));
    auto master = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    master.values.addFlags!UNIT_NPC_FLAGS(NpcFlag.flightMaster);
    anduin.read();

    // First talk: node 2 learned.
    anduin.write(Opcode.CMSG_TAXIQUERYAVAILABLENODES, ClientGuid(master.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_NEW_TAXI_PATH) && knowsNode(me.data.taxiMask, 2));
    // Then the map of the known nodes.
    anduin.write(Opcode.CMSG_TAXIQUERYAVAILABLENODES, ClientGuid(master.guid));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_SHOWTAXINODES]);

    ubyte[] flyTo(uint to)
    {
        ByteWriter w;
        w.put(master.guid);
        w.put(2u);
        w.put(to);
        return w.data.dup;
    }
    // Node 5 is not known yet.
    anduin.write(Opcode.CMSG_ACTIVATETAXI, flyTo(5));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_ACTIVATETAXIREPLY] && !anduin.session.character.taxi.flying);
    learnNode(me.data.taxiMask, 5);
    // Not from node 6: it is not this flight master's (20 yards off).
    learnNode(me.data.taxiMask, 6);
    {
        ByteWriter w;
        w.put(master.guid);
        w.put(6u);
        w.put(5u);
        anduin.write(Opcode.CMSG_ACTIVATETAXI, w.data.dup);
        assert(opcodesOf(anduin.read()) == [Opcode.SMSG_ACTIVATETAXIREPLY] && !anduin.session.character.taxi.flying,
            "another flight master's node");
    }
    anduin.write(Opcode.CMSG_ACTIVATETAXI, flyTo(5));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MONSTER_MOVE) && anduin.session.character.taxi.flying);
    assert(me.money == Copper(500 - 120) && me.values.get!UNIT_FIELD_MOUNTDISPLAYID != 0);
    assert(me.values.unitFlags & UnitFlags.taxiFlight);
    // 320 yards at 32 a second: about 10 s; half way it is in the air, half way along.
    anduin.session.update(5000.msecs);
    assert(me.position.x > -8820 && me.position.x < -8790 && me.position.z > 90, "the climb, then 140 yards east");
    anduin.session.update(6000.msecs);
    assert(!anduin.session.character.taxi.flying && me.values.get!UNIT_FIELD_MOUNTDISPLAYID == 0, "landed");
    assert(!(me.values.unitFlags & UnitFlags.taxiFlight));
}

/**
 * Logged out in flight: saved at the path point ahead with `taxi_path`; logged in again, the character flies on
 * from there along the rest of the leg, without paying, and lands at its end.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : taxiNodesFormat, taxiPathFormat, taxiPathNodeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : CharacterData, PlayerState;
    import dmangos.world.character.taxi : learnNode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // Node 2 by the trainer, node 5 320 yards east; the path has a point half way.
    context.editClientData.taxiNodes = typeof(context.editClientData.taxiNodes).parse(buildDbc(taxiNodesFormat,
        [taxiNodeRow(2, -8949, -132, 83.5f, creatureInnkeeper, creatureInnkeeper),
         taxiNodeRow(5, -8629, -132, 83.5f, creatureInnkeeper, creatureInnkeeper)]), "TaxiNodes.dbc");
    context.editClientData.taxiPaths = typeof(context.editClientData.taxiPaths).parse(buildDbc(taxiPathFormat, [[10u, 2, 5, 120]]),
        "TaxiPath.dbc");
    context.editClientData.taxiPathNodes = typeof(context.editClientData.taxiPathNodes).parse(buildDbc(taxiPathNodeFormat,
        [taxiPathNodeRow(1, 10, 0, -8949, -132, 100),
         taxiPathNodeRow(2, 10, 1, -8789, -132, 100),
         taxiPathNodeRow(3, 10, 2, -8629, -132, 100)]), "TaxiPathNode.dbc");
    context.editClientData.buildIndexes();

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    auto me = cast(PlayerState) anduin.session.state;
    me.receive(Copper(500));
    learnNode(me.data.taxiMask, 2);
    learnNode(me.data.taxiMask, 5);
    auto master = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    master.values.addFlags!UNIT_NPC_FLAGS(NpcFlag.flightMaster);
    anduin.read();
    ByteWriter w;
    w.put(master.guid);
    w.put(2u);
    w.put(5u);
    anduin.write(Opcode.CMSG_ACTIVATETAXI, w.data);
    anduin.read();
    assert(anduin.session.character.taxi.flying && me.money == Copper(380));
    anduin.session.update(3000.msecs); // short of the middle point
    assert(me.data.taxiPath == "1#10", me.data.taxiPath);

    // Out, in flight: saved at the point ahead, unmounted, the flight kept.
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    const saved = db.progressSaves[$ - 1];
    assert(saved.taxiPath == "1#10");
    assert(saved.position.x == -8789 && saved.position.z == 100, "at the point it flies on from");

    // In again: flying on from there, mounted, for nothing.
    auto again = loggedIn(context, db, 7, "Anduin", saved.position, AccountLevel.gameMaster, raceHuman, 0, 1,
        (ref CharacterData c) { c.taxiPath = saved.taxiPath; c.money = 380; });
    auto back = cast(PlayerState) again.session.state;
    assert(again.session.character.taxi.flying && back.money == Copper(380));
    assert(back.values.get!UNIT_FIELD_MOUNTDISPLAYID != 0 && (back.values.unitFlags & UnitFlags.taxiFlight));
    const spline = again.session.character.taxi.taxiSpline; // sent as login ends (the login packets were read)
    assert(spline.path[0].x == -8789 && spline.duration > 4500 && spline.duration < 5500, "the second half");
    again.session.update(6000.msecs); // 160 yards: 5 s
    assert(!again.session.character.taxi.flying && back.position.x > -8640, "landed at node 5");
    assert(back.data.taxiPath is null);
}
