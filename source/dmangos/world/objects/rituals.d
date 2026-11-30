/**
 * Summoning a player: the warlocks' Ritual of Summoning, the meeting stones' summons, and the request the summoned
 * player answers (CMaNGOS's `Spell::EffectTransmitted` for `GAMEOBJECT_TYPE_SUMMONING_RITUAL`, `GameObject::Use` and
 * `TriggerSummoningRitual`, `Spell::EffectSummonPlayer`, `Player::SummonIfPossible`).
 *
 * The ritual's spell (698; a meeting stone's 23598) is channelled; its portal stands where the caster does, owned by
 * it, with the caster as its first participant and the caster's target as the one to summon. Others of the
 * caster's group click it (`CMSG_GAMEOBJ_USE`, while the caster still channels, not in combat if its spell is not
 * for combat): each joins once and channels the ritual too (or casts the portal's own animation spell). With as
 * many participants as the portal needs (`reqParticipants`, the caster counted), every channel ends, the portal
 * goes, and the caster casts the portal's spell (7720) at the target. The portal goes too when the caster's channel
 * ends early.
 *
 * `SPELL_EFFECT_SUMMON_PLAYER` asks the target: `SMSG_SUMMON_REQUEST` with the summoner, its area and two minutes to
 * answer; the summoner's place is kept. The client accepts with `CMSG_SUMMON_RESPONSE` (the summoner's guid; it
 * says nothing to decline, the request just runs out): alive, out of combat, within the two minutes and for that
 * summoner, the player stops any flight and is teleported there.
 *
 * A meeting stone (`GAMEOBJECT_TYPE_MEETINGSTONE`) used with a group mate targeted, both within its levels, starts
 * the meeting stones' ritual (two participants: the user and one more).
 */
module dmangos.world.objects.rituals;

/// `MAX_PLAYER_SUMMON_DELAY`: how long a summons may be accepted, in seconds.
enum uint summonAcceptSeconds = 2 * 60;

unittest
{
    import dmangos.protocol.packet : packet;
    import dmangos.protocol.teleport : ServerSummonRequest;

    // `SMSG_SUMMON_REQUEST`: the summoner, its area, the milliseconds before the request runs out.
    assert(packet(ServerSummonRequest(0x42, 12, summonAcceptSeconds * 1000)).body_
        == [0x42, 0, 0, 0, 0, 0, 0, 0, 12, 0, 0, 0, 0xC0, 0xD4, 0x01, 0]);
}

/// A summoning portal's data (`GAMEOBJECT_TYPE_SUMMONING_RITUAL`).
struct RitualData
{
    uint participants; /// `reqParticipants`, the caster counted
    uint spell;        /// cast by the caster at the target when they are all there
    uint animSpell;    /// cast by each who joins; none: they channel the ritual's spell
    bool persistent;   /// it stays for another ritual
    bool grouped;      /// only the caster's group may join (`castersGrouped`)

    /// From the template's data.
    static RitualData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return RitualData(cast(uint) data[0], cast(uint) data[1], cast(uint) data[2], data[3] != 0, data[6] != 0);
    }
}

unittest
{
    int[24] portal = [3, 7720, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    assert(RitualData.of(portal[]) == RitualData(3, 7720, 0, false, true));
}

/// See the module documentation.
final class Rituals
{
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes : ByteReader, ByteWriter;

    private Character me;

    ///
    this(Character me)
    {
        this.me = me;
    }

    import dmangos.cluster.protocol : PartySummon;
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.objects.rituals : RitualData, summonAcceptSeconds;
    import dmangos.world.spells.spellcast : duration, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.objects.updatefields;

    /// The ten raiders at a faction lord's ritual visibly channel the altar's own animation.
    package(dmangos.world) bool channelRitualAt(GameObject go, uint animation)
    {
        if (auto spell = me.env.worldData.spells.spell(animation))
        {
            me.channelObject = go.guid;
            me.startChannel(spell, go.guid);
            return channelsRitualAt(go.guid);
        }
        return false;
    }

    package(dmangos.world) bool channelsRitualAt(ulong guid)
    {
        return me.channelSpell !is null && me.channelTarget == guid;
    }

    private ulong ritualPortal; /// the portal of the ritual this player channels; 0: none
    package(dmangos.world) ulong ritualChannelOwner; /// also set for a participant whose portal is owned by another player

    private PartySummon summonPoint; // a summons waiting for the player's answer
    private ulong latestSummon;
    private ulong consumedSummon; // the offer this session took in the database, whose move did not go through
    private enum ubyte summonOfferVersion = 1;

    package(dmangos.world) void writeSummonOffer(ref ByteWriter writer)
    {
        import dmangos.serialization : serialize;

        writer.put(latestSummon);
        serialize(writer, summonPoint);
    }

    package(dmangos.world) void readSummonOffer(ref ByteReader reader)
    {
        import dmangos.serialization : deserialize;

        latestSummon = reader.read!ulong;
        summonPoint = deserialize!PartySummon(reader);
    }

    package(dmangos.world) void openPartySummonCheckpoint(scope const(imported!"dmangos.world.session".GatewayRecoveryCheckpoints)* checkpoints)
    {
        import dmangos.log : warning;
        import dmangos.serialization : deserialize;
        import dmangos.world.instances.instancescripting : fromHex;

        if (!me.env.settings.cluster.enabled)
            return;
        if (checkpoints is null)
        {
            me.env.worldDatabase.deletePartySummonOffer(me.player.data.guid);
            return;
        }
        try
        {
            const checkpoint = checkpoints.summonOffer;
            latestSummon = checkpoint.sequence;
            if (!checkpoint.state.length)
                return;
            auto state = ByteReader(fromHex(checkpoint.state));
            const home = me.connection.gatewayHome;
            if (state.read!ubyte != summonOfferVersion || state.read!ushort != home.node
                || state.read!ulong != home.incarnation)
                return;
            const offer = deserialize!PartySummon(state);
            if (offer.target == me.player.guid && offer.sequence == latestSummon && offer.expires > me.env.unixTime)
                showPartySummon(offer);
        }
        catch (Exception error)
            warning!"could not restore the party summon offer for player %s: %s"(me.player.data.guid, error.msg);
    }

    /// Whether `t` is a summoning portal (`SPELL_EFFECT_TRANS_DOOR` makes one instead of a bobber).
    package(dmangos.world) static bool isRitualPortal(const(imported!"dmangos.world.objects.gameobject".GameObjectTemplate)* t)
    {
        return t !is null && t.type == GameObjectType.summoningRitual;
    }

    /**
     * The ritual's portal (effect `i` of `spell`): where the caster stands, owned by it, the caster its first
     * participant and the caster's target the one to summon; the caster's channel is at it.
     */
    package(dmangos.world) void openRitualPortal(const(SpellInfo)* spell, size_t i)
    {
        const entry = cast(uint) spell.miscValue[i];
        const t = entry in me.env.worldData.gameObjectTemplates;
        if (!isRitualPortal(t))
            return;
        closeRitualPortal();
        const at = me.player.position;
        GameObjectSpawn spawn = {guid: me.ids.nextTemporaryCounter(), entry: entry, map: me.map.id, x: at.x, y: at.y,
            z: at.z, orientation: at.orientation, respawnSeconds: -1};
        spawn.rotation = [0, 0, sin(at.orientation / 2), cos(at.orientation / 2)];
        auto go = new GameObject(spawn, t);
        go.owner = me.player.guid;
        go.instanceId = me.map.instanceId;
        go.ritualSpell = spell.id;
        go.ritualUsers = [me.player.guid];
        go.ritualTarget = me.player.values.get!UNIT_FIELD_TARGET;
        go.values.set!OBJECT_FIELD_CREATED_BY(me.player.guid);
        go.values.set!GAMEOBJECT_LEVEL(me.player.data.level);
        me.map.addObject(go);
        ritualPortal = go.guid;
        me.channelObject = go.guid; // the channel is at it
    }

    /// The caster's channel ended: its portal goes (`Unit::RemoveGameObject` at the spell's end).
    package(dmangos.world) void closeRitualPortal()
    {
        if (ritualPortal && me.map !is null)
            me.map.removeObject(ritualPortal);
        ritualPortal = 0;
    }

    /// Only a player-owned ritual follows its caster. An altar belongs to its own map.
    package(dmangos.world) bool carriesRitualChannel()
    {
        return ritualChannelOwner != 0;
    }

    package(dmangos.world) ulong currentRitualOwner()
    {
        import dmangos.world.cluster.replication : Replica;

        if (auto go = me.map.gameObjectAt(me.channelTarget))
            return isRitualPortal(go.template_) ? go.owner : 0;
        if (auto mirror = cast(Replica) me.map.findObject(me.channelTarget))
            if (mirror.fields.type == TypeId.gameObject
                && isRitualPortal(mirror.fields.get!OBJECT_FIELD_ENTRY in me.env.worldData.gameObjectTemplates))
                return mirror.fields.get!OBJECT_FIELD_CREATED_BY;
        return 0;
    }

    package(dmangos.world) const(ubyte)[] takeRitualHandoff()
    {
        const state = ritualPortalState();
        if (state.length)
            closeRitualPortal();
        return state;
    }

    package(dmangos.world) const(ubyte)[] ritualPortalState()
    {
        import dmangos.serialization : serialize;

        auto go = me.map.gameObjectAt(ritualPortal);
        if (go is null || go.owner != me.player.guid || !channelsRitualAt(go.guid))
            return null;
        ByteWriter state;
        state.put(me.map.instanceId);
        serialize(state, go.spawn);
        state.put(go.ritualSpell);
        state.put(go.ritualTarget);
        state.put(cast(uint) go.ritualUsers.length);
        foreach (guid; go.ritualUsers)
            state.put(guid);
        go.saveState(state, me.fleet.transportNow());
        return state.data;
    }

    package(dmangos.world) void restoreRitualHandoff(ref ByteReader reader)
    {
        auto state = ByteReader(reader.readBytes(reader.read!uint));
        if (!state.empty)
            restoreRitualPortal(state);
        if (me.channelSpell !is null && !ritualChannelOwner)
            ritualChannelOwner = currentRitualOwner();
    }

    package(dmangos.world) bool restoreRitualPortal(ref ByteReader state)
    {
        import dmangos.serialization : deserialize;
        import dmangos.world.objects : temporaryCounterStart;

        if (state.empty || me.channelSpell is null || state.read!uint != me.map.instanceId)
            return false;
        const spawn = deserialize!GameObjectSpawn(state);
        const proto = spawn.entry in me.env.worldData.gameObjectTemplates;
        if (!isRitualPortal(proto) || spawn.guid < temporaryCounterStart || spawn.guid > 0xFF_FFFF
            || spawn.map != me.map.id || !me.env.clientData.isValidMapCoord(spawn.map, spawn.x, spawn.y, spawn.z, spawn.orientation))
            return false;
        auto go = new GameObject(spawn, proto);
        if (go.guid != me.channelTarget)
            return false;
        go.ritualSpell = state.read!uint;
        go.ritualTarget = state.read!ulong;
        const count = state.read!uint;
        if (go.ritualSpell != me.channelSpell.id || !count || count > RitualData.of(proto.data[]).participants)
            return false;
        foreach (_; 0 .. count)
            go.ritualUsers ~= state.read!ulong;
        if (go.ritualUsers[0] != me.player.guid)
            return false;
        go.owner = me.player.guid;
        go.instanceId = me.map.instanceId;
        go.loadState(state, me.fleet.transportNow());
        me.map.addObject(go);
        ritualPortal = go.guid;
        return true;
    }

    import std.math : cos, sin;

    /**
     * A player clicks the portal `go` (`GameObject::Use`): it joins the ritual once, and when enough have joined
     * the ritual is done.
     */
    package(dmangos.world) void joinRitual(GameObject go)
    {
        const r = RitualData.of(go.template_.data[]);
        enum uint notInCombat = 0x10000000; // SPELL_ATTR_NOT_IN_COMBAT_ONLY_PEACEFUL
        const summonSpell = me.env.worldData.spells.spell(r.spell);
        if (summonSpell !is null && (summonSpell.attributes & notInCombat) && me.inCombat)
            return;
        auto owner = go.owner ? me.players.onlinePlayer(go.owner) : null;
        if (go.owner)
        {
            // The caster's group only, the caster not again, and only while it channels.
            if (owner is null || owner is me || owner.map !is me.map || !owner.rituals.channelsRitualAt(go.guid)
                    || !me.groups.sameGroup(me.player.guid, go.owner))
                return;
        }
        else if (go.ritualUsers.length && r.grouped && !me.groups.sameGroup(me.player.guid, go.ritualUsers[0]))
            return;
        import std.algorithm.searching : canFind;

        if (go.owner && !r.animSpell)
            pruneRitualChannels(go);
        if (go.ritualUsers.canFind(me.player.guid))
            return;
        go.ritualUsers ~= me.player.guid;
        if (const anim = r.animSpell ? me.env.worldData.spells.spell(r.animSpell) : null)
            me.castSpell(anim, SpellTargets(TargetFlags.self, 0), false, 0);
        else if (const ritual = me.env.worldData.spells.spell(go.ritualSpell))
        {
            me.channelObject = go.guid; // the ritual's channel alone, without its effects (`TRIGGERED_CHANNEL_ONLY`)
            me.startChannel(ritual, go.guid);
        }
        if (go.ritualUsers.length >= r.participants)
            completeRitual(go, r, owner);
        else if (owner !is null)
            owner.checkpointSummons(true);
    }

    private void pruneRitualChannels(GameObject go)
    {
        import dmangos.world.cluster.replication : Replica;

        size_t kept;
        foreach (guid; go.ritualUsers)
        {
            if (guid != go.owner)
            {
                if (auto member = me.players.onlinePlayer(guid))
                {
                    if (member.map !is me.map || !member.rituals.channelsRitualAt(go.guid))
                        continue;
                }
                else if (auto mirror = cast(Replica) me.map.findObject(guid))
                {
                    if (mirror.fields.type != TypeId.player || mirror.fields.get!UNIT_FIELD_CHANNEL_OBJECT != go.guid)
                        continue;
                }
                else
                    continue;
            }
            go.ritualUsers[kept++] = guid;
        }
        go.ritualUsers.length = kept;
    }

    /// Enough have joined (`TriggerSummoningRitual`): the channels end, the portal goes, the summons is cast.
    private void completeRitual(GameObject go, const RitualData r, Character owner)
    {
        auto caster = owner !is null ? owner : go.ritualUsers.length ? me.players.onlinePlayer(
            go.ritualUsers[0]) : null;
        const target = go.ritualTarget;
        foreach (guid; go.ritualUsers)
        {
            if (auto user = me.players.onlinePlayer(guid))
            {
                if (user.map is me.map && user.rituals.channelsRitualAt(go.guid))
                    user.endChannel(false);
            }
            else if (owner !is null)
                owner.rituals.sendRitualAction(PartySummon.Action.finishRitual, guid, go.guid);
        }
        if (r.persistent)
            go.ritualUsers = null;
        else
            me.map.removeObject(go.guid);
        if (caster !is null && caster.player !is null)
            if (const spell = me.env.worldData.spells.spell(r.spell))
            {
                import dmangos.world.spells.spellids : SpellEffect;

                if (spell.hasEffect(SpellEffect.summonPlayer) && !me.map.unit(target))
                    caster.rituals.summonPlayerEffect(target);
                else
                    caster.castSpell(spell, SpellTargets(TargetFlags.unit, target), true, 0);
            }
    }

    /**
     * `SPELL_EFFECT_SUMMON_PLAYER` at `target`: it is asked to come here (`SMSG_SUMMON_REQUEST`), unless Evil Twin
     * makes it ignore summonses.
     */
    package(dmangos.world) void summonPlayerEffect(ulong target)
    {
        sendRitualAction(PartySummon.Action.invite, target);
    }

    package(dmangos.world) void sendRitualAction(PartySummon.Action action, ulong target, ulong portal = 0)
    {
        auto group = me.groups.of(me.player.guid);
        if (group is null || target == me.player.guid || !group.isMember(target))
            return;
        const at = me.player.position;
        const area = me.player.area ? me.player.area : me.player.data.zone;
        const deadline = me.env.unixTime + (action == PartySummon.Action.invite ? summonAcceptSeconds : 5);
        const offer = PartySummon(me.ids.nextGameplaySequence(), me.player.guid, target, group.id,
            me.map.id, me.map.instanceId, area, at.x, at.y, at.z, deadline, action: action, portal: portal);
        me.groupRelay.routePartySummon(offer);
    }

    package(dmangos.world) void offerPartySummon(const ref PartySummon offer)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import dmangos.serialization : serialize;
        import dmangos.world.instances.instancescripting : toHex;

        if (offer.action == PartySummon.Action.finishRitual)
        {
            if (offer.portal && me.map.id == offer.map && me.map.instanceId == offer.instance && channelsRitualAt(offer.portal))
                me.endChannel(false);
            return;
        }
        enum uint evilTwin = 23445;
        if (offer.sequence <= latestSummon || me.player.auras.find(evilTwin) !is null)
            return;
        const home = me.connection.gatewayHome;
        if (home.node)
        {
            ByteWriter checkpoint;
            checkpoint.put(summonOfferVersion);
            checkpoint.put(home.node);
            checkpoint.put(home.incarnation);
            serialize(checkpoint, offer);
            try
            {
                if (!me.env.worldDatabase.publishPartySummonOffer(me.player.data.guid, offer.sequence, toHex(checkpoint.data)))
                    return;
            }
            catch (DatabaseException error)
            {
                warning!"could not save a party summon for player %s: %s"(me.player.data.guid, error.msg);
                return;
            }
        }
        latestSummon = offer.sequence;
        showPartySummon(offer);
    }

    private void showPartySummon(const ref PartySummon offer)
    {
        summonPoint = offer;
        const ms = cast(uint) (offer.expires - me.env.unixTime) * 1000;
        import dmangos.protocol.packet : packet;
        import dmangos.protocol.teleport : ServerSummonRequest;

        me.deliver(packet(ServerSummonRequest(offer.summoner, offer.area, ms)));
    }

    /**
     * The client accepts a summons (`HandleSummonResponseOpcode`, `Player::SummonIfPossible`); a game master's mass
     * summon is answered the same way (`dmangos.world.gm.admin`).
     */
    @Handles(Opcode.CMSG_SUMMON_RESPONSE, WorldState.inWorld)
    void handleSummonResponse(const imported!"dmangos.world.session.packets".ClientSummonResponse response)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.core.defines : UnitFlags;

        if (imported!"dmangos.world.gm.admin".acceptGmSummonOffer(me))
            return;
        const summoner = response.summoner;
        if (!me.player.alive || me.inCombat)
            return;
        const point = summonPoint;
        if (summoner != point.summoner || point.summoner == 0 || point.expires <= me.env.unixTime)
            return;
        // A database that is slow or away would stop a move to another node after the offer is spent: the offer
        // stays, shown again, and is taken once the writes go through.
        if (!me.context.settleWrites())
            return showPartySummon(point);
        if (me.connection.gatewayHome.node && consumedSummon != point.sequence)
            try
            {
                if (!me.env.worldDatabase.consumePartySummonOffer(me.player.data.guid, point.sequence))
                    return;
                consumedSummon = point.sequence;
            }
            catch (DatabaseException error)
            {
                warning!"could not consume the party summon for player %s: %s"(me.player.data.guid, error.msg);
                return;
            }
        summonPoint = PartySummon.init;
        if (me.taxi.flying) // the flight stops (`TaxiFlightInterrupt`)
        {
            me.taxi.taxiDestination = 0;
            me.player.data.taxiPath = null;
            me.player.values.set!UNIT_FIELD_MOUNTDISPLAYID(0u);
            me.player.values.set!UNIT_FIELD_FLAGS(me.player.values.get!UNIT_FIELD_FLAGS & ~UnitFlags.taxiFlight);
        }
        if (!me.teleportTo(point.map, Position(point.x, point.y, point.z, me.player.position.orientation),
            null, point.instance) && me.player !is null && !me.context.settleWrites())
            showPartySummon(point); // the move to another node waits on the database: the offer is accepted again
    }

    /**
     * A meeting stone used (`GAMEOBJECT_TYPE_MEETINGSTONE`): with a group mate targeted, both within the stone's
     * levels (data 0 and 1), the user casts the meeting stones' ritual (23598) at itself.
     */
    package(dmangos.world) void useMeetingStoneToSummon(GameObject go)
    {
        enum uint meetingStoneRitual = 23598;
        const target = me.player.values.get!UNIT_FIELD_TARGET;
        if (!target || target == me.player.guid || !me.groups.sameGroup(me.player.guid, target))
            return;
        uint mateLevel;
        if (auto mate = me.players.onlinePlayer(target))
        {
            if (mate.character !is null)
                mateLevel = mate.character.data.level;
        }
        else if (const presence = me.players.remotePlayer(target))
            mateLevel = presence.entry.level;
        if (!mateLevel)
            return;
        const minLevel = cast(uint) go.template_.data[0], maxLevel = cast(uint) go.template_.data[1];
        foreach (level; [me.player.data.level, mateLevel])
            if (level < minLevel || level > maxLevel)
                return;
        if (const spell = me.env.worldData.spells.spell(meetingStoneRitual))
            me.castSpell(spell, SpellTargets(TargetFlags.unit, me.player.guid), false, 0);
    }
}

/**
 * Ritual of Summoning: the warlock's portal, two group mates joining, the summons sent to the target, who accepts
 * and comes; a stranger cannot join; the portal goes with an early end of the channel.
 */
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;
    import dmangos.world.spells.spellcast : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.spellids : SpellEffect;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields : UNIT_CHANNEL_SPELL, UNIT_FIELD_CHANNEL_OBJECT;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[6u, 120_000, 0, 120_000]]), "SpellDuration.dbc");
    enum uint ritual = 698, summons = 7720, portalEntry = 36727;
    with (context.data.spells)
    {
        spells[ritual] = testSpell(ritual, SpellEffect.transDoor, 1, 0);
        spells.edit(ritual).miscValue[0] = portalEntry;
        spells.edit(ritual).attributesEx = 0x4; // channelled
        spells.edit(ritual).casting.durationIndex = 6;
        spells[summons] = testSpell(summons, SpellEffect.summonPlayer, 0, 0);
    }
    GameObjectTemplate portal = {entry: portalEntry, type: GameObjectType.summoningRitual, displayId: 1,
        name: "Summoning Portal"};
    portal.data[0] = 3;
    portal.data[1] = summons;
    portal.data[6] = 1; // the caster's group only
    context.data.gameObjectTemplates[portalEntry] = portal;

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948, -132, 83.5f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8948, -133, 83.5f));
    auto uther = loggedIn(context, db, 10, "Uther", Position(-8900, -100, 83.5f));
    auto bolvar = loggedIn(context, db, 11, "Bolvar", Position(-8949, -133, 83.5f));
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("varian"));
    varian.write(Opcode.CMSG_GROUP_ACCEPT, null);
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("uther"));
    uther.write(Opcode.CMSG_GROUP_ACCEPT, null);
    auto me = anduin.session.inWorld;
    me.player.spells ~= ritual;
    auto map = context.map(0);
    anduin.read();
    jaina.read();
    varian.read();
    uther.read();
    bolvar.read();
    GameObject portalHere()
    {
        GameObject found;
        map.forEachObject((imported!"dmangos.world.core.map".MapObject o) {
            if (auto go = cast(GameObject) o)
                if (go.template_.entry == portalEntry)
                    found = go;
        });
        return found;
    }

    // Uther targeted, the ritual begins: the portal at the warlock, who channels at it.
    anduin.write(Opcode.CMSG_SET_SELECTION, ClientGuid(uther.session.character.guid));
    ByteWriter cast_;
    cast_.put(ritual);
    SpellTargets(TargetFlags.self, 0).write(cast_);
    anduin.write(Opcode.CMSG_CAST_SPELL, cast_.data);
    auto go = portalHere();
    assert(go !is null && go.owner == me.player.guid && go.ritualUsers == [me.player.guid]);
    assert(go.ritualTarget == uther.session.character.guid);
    assert(me.player.values.get!UNIT_CHANNEL_SPELL == ritual && me.player.values.get!UNIT_FIELD_CHANNEL_OBJECT == go.guid);

    // A stranger cannot join; Jaina can, once, and channels too.
    bolvar.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(go.guid));
    assert(go.ritualUsers.length == 1);
    jaina.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(go.guid));
    jaina.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(go.guid));
    assert(go.ritualUsers.length == 2, "once each");
    assert(jaina.session.character.values.get!UNIT_CHANNEL_SPELL == ritual);
    uther.read();

    // The third: the channels end, the portal goes, Uther is asked.
    varian.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(go.guid));
    assert(portalHere() is null);
    assert(me.player.values.get!UNIT_CHANNEL_SPELL == 0 && jaina.session.character.values.get!UNIT_CHANNEL_SPELL == 0);
    auto request = ByteReader(bodyOf(uther.read(), Opcode.SMSG_SUMMON_REQUEST));
    assert(request.read!ulong == me.player.guid);
    request.read!uint; // the area
    assert(request.read!uint == 120_000);

    // A wrong summoner is ignored; the right one brings him over, once.
    uther.write(Opcode.CMSG_SUMMON_RESPONSE, ClientSummonResponse(jaina.session.character.guid));
    assert(!opcodesOf(uther.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK));
    uther.write(Opcode.CMSG_SUMMON_RESPONSE, ClientSummonResponse(me.player.guid));
    assert(opcodesOf(uther.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK), "teleported to the warlock");
    uther.write(Opcode.CMSG_SUMMON_RESPONSE, ClientSummonResponse(me.player.guid));
    assert(!opcodesOf(uther.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK), "once");

    // Begun again and cancelled: the portal goes with the channel.
    anduin.write(Opcode.CMSG_CAST_SPELL, cast_.data);
    assert(portalHere() !is null);
    ByteWriter cancel;
    cancel.put(ritual);
    anduin.write(Opcode.CMSG_CANCEL_CHANNELLING, cancel.data);
    assert(portalHere() is null);

    // A third attempt survives a clean move with the same portal, channel and summon target.
    auto next = newCreationContext(db);
    next.data.gameObjectTemplates[portalEntry] = portal;
    with (next.data.spells)
        spells[ritual] = *context.spellInfo(ritual);
    auto relay = new TestPlayerRelay(context, next);
    const at = me.player.position;
    auto nearby = next.summonCreature(next.map(0), creatureInnkeeper, at, TempSpawnType.manual, 0, 0);
    map.replicaCreated(2, cellKeyAt(at.x, at.y), nearby.guid, encodeState(nearby, 0));
    anduin.write(Opcode.CMSG_CAST_SPELL, cast_.data);
    auto original = portalHere();
    assert(original !is null && me.actAtReplica(nearby.guid, ArrivalAction.init));
    assert(relay.remote !is null && portalHere() is null);
    auto moved = relay.remote.inWorld;
    auto restored = next.map(0).gameObjectAt(original.guid);
    assert(restored !is null && restored.owner == moved.player.guid && restored.ritualTarget == original.ritualTarget);
    assert(restored.ritualUsers == original.ritualUsers && moved.rituals.channelsRitualAt(original.guid));
    anduin.write(Opcode.CMSG_CANCEL_CHANNELLING, cancel.data);
    assert(next.map(0).gameObjectAt(original.guid) is null);
}

/// A party summons reaches a distant member and can be accepted once after another handoff.
unittest
{
    import dmangos.cluster.protocol : GroupMemberState, GroupState, PartySummon, PresenceEntry;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto casterNode = newCreationContext(db), calledNode = newCreationContext(db), next = newCreationContext(db);
    const casterAt = Position(-8949.95f, -132.49f, 83.53f), calledAt = Position(-8835, 615, 93);
    auto caller = loggedIn(casterNode, db, 7, "Anduin", casterAt);
    auto called = loggedIn(calledNode, db, 8, "Jaina", calledAt);
    const group = GroupState(id: 6, leader: 7, leaderName: "Anduin",
        members: [GroupMemberState(7, "Anduin"), GroupMemberState(8, "Jaina")]);
    casterNode.groups.mirror(group);
    calledNode.groups.mirror(group);
    next.groups.mirror(group);

    auto relay = new TestPlayerRelay(calledNode, next);
    casterNode.nodeId = 1;
    calledNode.nodeId = 2;
    next.nodeId = 3;
    casterNode.presence(2, true, [PresenceEntry(guid: 8, name: "Jaina")], null);

    PartySummon sent;
    casterNode.cluster.sendPartySummon = (ushort peer, const ref PartySummon offer) {
        assert(peer == 2 && offer.summoner == 7 && offer.target == 8);
        sent = offer;
        calledNode.groupRelay.routePartySummon(offer, 1);
        calledNode.groupRelay.routePartySummon(offer, 1);
        return true;
    };
    called.read();
    caller.session.inWorld.rituals.summonPlayerEffect(8);
    uint requests;
    foreach (packet; called.read())
        if (packet.opcode == Opcode.SMSG_SUMMON_REQUEST)
        {
            auto reply = ByteReader(packet.body_);
            assert(reply.read!ulong == 7);
            ++requests;
        }
    assert(requests == 1 && sent.sequence && sent.expires == casterNode.unixTime + 120);

    const cell = cellKeyAt(calledAt.x, calledAt.y);
    auto nearby = next.summonCreature(next.map(0), creatureInnkeeper, calledAt, TempSpawnType.manual, 0, 0);
    assert(nearby !is null);
    calledNode.map(0).replicaCreated(3, cell, nearby.guid, encodeState(nearby, 0));
    assert(called.session.inWorld.actAtReplica(nearby.guid, ArrivalAction.init));
    assert(relay.remote !is null);
    called.read();
    next.groupRelay.routePartySummon(sent, 2);
    assert(!opcodesOf(called.read()).canFind(Opcode.SMSG_SUMMON_REQUEST));
    called.write(Opcode.CMSG_SUMMON_RESPONSE, ClientSummonResponse(7));
    assert(opcodesOf(called.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK));
    called.write(Opcode.CMSG_SUMMON_RESPONSE, ClientSummonResponse(7));
    assert(!opcodesOf(called.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK));
}
