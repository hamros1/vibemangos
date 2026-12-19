/// Spells and channels carried between nodes, or restored after a node is lost. Mixed into Spells.
module dmangos.world.spells.spellhandoff;

package mixin template PlayerSpellHandoff()
{
    private static struct CameraHandoff
    {
        ulong guid;
        Position at;
        bool owned;
    }

    package(dmangos.world) bool cameraChannel()
    {
        import std.algorithm.searching : canFind;

        return channel.spell !is null && channel.target && me.state.values.get!PLAYER_FARSIGHT == channel.target
            && (farSightSpot == channel.target || channel.spell.hasEffect(SpellEffect.bindSight)
                || channel.spell.casting.applyAuraName[].canFind(AuraType.bindSight));
    }

    package(dmangos.world) CameraHandoff takeCameraHandoff()
    {
        const camera = cameraHandoffState();
        if (camera.owned)
            removeFarSightSpot();
        return camera;
    }

    private CameraHandoff cameraHandoffState()
    {
        if (!cameraChannel())
            return CameraHandoff.init;
        bool watching;
        const at = me.map.eyeOf(character, watching);
        return watching ? CameraHandoff(channel.target, at, farSightSpot != 0) : CameraHandoff.init;
    }

    package(dmangos.world) void restoreCameraHandoff(ref ByteReader reader)
    {
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.dynobject : DynamicObject;
        import dmangos.world.objects : counterOf, highGuidOf, HighGuid, temporaryCounterStart;
        import dmangos.world.spells.casting : radius;

        const camera = deserialize!CameraHandoff(reader);
        const at = camera.at;
        if (!camera.guid || channel.spell is null || camera.guid != channel.target
            || !env.clientData.isValidMapCoord(me.map.id, at.x, at.y, at.z, at.orientation))
            return;
        if (camera.owned)
        {
            const counter = counterOf(camera.guid);
            if (highGuidOf(camera.guid) != HighGuid.dynamicObject || counter < temporaryCounterStart)
                return;
            foreach (effect, command; channel.spell.effect)
                if (command == SpellEffect.addFarsight)
                {
                    auto spot = new DynamicObject(counter, me.state.guid, channel.spell.id, effect,
                        radius(*channel.spell, effect, env.clientData), at);
                    me.map.addObject(spot);
                    farSightSpot = spot.guid;
                    seeFrom(spot.guid);
                    return;
                }
            return;
        }
        me.map.retainEye(me.state.guid, camera.guid, at);
        seeFrom(camera.guid);
    }

    package(dmangos.world) bool carriesChannelOnHandoff()
    {
        import dmangos.world.objects : highGuidOf, HighGuid, isCreatureGuid;
        import std.algorithm.comparison : among;
        import std.algorithm.searching : any;

        if (channel.spell is null || channel.spell.casting.applyAuraName[].any!(a =>
            a.among(AuraType.modCharm, AuraType.modPossess, AuraType.modPossessPet)))
            return false;
        if (channel.followingNamedCreature || rituals.carriesRitualChannel() || cameraChannel())
            return true;
        if (channel.spell.hasEffect(SpellEffect.persistentAreaAura))
            return persistentAreas.length != 0;
        if (fishing.bobber && channel.target == fishing.bobber && !fishing.bobberLooted)
            if (auto go = me.map.gameObjectAt(fishing.bobber))
                return go.owner == me.state.guid;
        if (me.state.values.get!PLAYER_FARSIGHT || channel.spell.hasEffect(SpellEffect.bindSight)
            || !(highGuidOf(channel.target).among(HighGuid.player, HighGuid.pet) || isCreatureGuid(channel.target)))
            return false;
        return !channel.spell.casting.applyAuraName[].any!(a => a == AuraType.bindSight);
    }

    package(dmangos.world) const(ubyte)[] groundRecoveryState()
    {
        import dmangos.world.spells.persistentareas : writeGroundAreas;
        import std.algorithm.searching : any;

        const groundChannel = channel.spell !is null && persistentAreas.any!(area => area.spell is channel.spell);
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        state.put(groundChannel ? channel.spell.id : 0u);
        if (groundChannel)
        {
            state.put(channel.target);
            state.put(channel.timer);
            state.put(channel.costTimer);
        }
        writeGroundAreas(persistentAreas, state);
        return state.data;
    }

    package(dmangos.world) void restoreGroundRecovery(ref ByteReader state)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.persistentareas : readGroundAreas;
        import std.algorithm.comparison : max;
        import std.algorithm.searching : any;

        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        const id = state.read!uint;
        ulong target;
        int remaining, nextCost;
        if (id)
        {
            target = state.read!ulong;
            remaining = state.read!int - elapsed;
            nextCost = state.read!int;
        }
        auto caster = Caster.of(character);
        persistentAreas = readGroundAreas(caster, state, elapsed);
        if (remaining > 0 && channel.spell is null)
            if (const spell = env.spellInfo(id))
                if (persistentAreas.any!(area => area.spell is spell))
                {
                    channel.spell = spell;
                    channel.target = target;
                    channel.timer = remaining;
                    channel.costTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
                    channel.show();
                }
    }

    package(dmangos.world) void writeChannelAndGroundHandoff(ref ByteWriter writer)
    {
        import dmangos.world.spells.persistentareas : detachGroundAreas, writeGroundAreas;

        const active = channel.spell !is null;
        if (!persistentAreas.length && !active)
        {
            writer.put(0u);
            return;
        }
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(active ? channel.spell.id : 0u);
        if (active)
        {
            state.put(channel.target);
            state.put(channel.timer);
            state.put(channel.costTimer);
            state.put(pushbacks);
            state.put(channel.namedSequence);
            if (channel.namedSequence)
            {
                state.put(channel.namedPeer);
                state.put(channel.namedConfirmed);
                state.put(channel.creditPeer);
            }
        }
        writeGroundAreas(persistentAreas, state);
        state.put(rituals.ritualChannelOwner);
        detachGroundAreas(me.map, persistentAreas);
        writer.put(cast(uint) state.data.length);
        writer.putBytes(state.data);
    }

    package(dmangos.world) void readChannelAndGroundHandoff(ref ByteReader reader)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.persistentareas : readGroundAreas;

        auto state = ByteReader(reader.readBytes(reader.read!uint));
        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        if (const id = state.read!uint)
        {
            channel.spell = env.spellInfo(id);
            channel.target = state.read!ulong;
            channel.timer = state.read!int;
            channel.costTimer = state.read!int;
            pushbacks = state.read!uint;
            channel.namedSequence = state.read!ulong;
            channel.followingNamedCreature = channel.namedSequence != 0;
            if (channel.followingNamedCreature)
            {
                channel.namedPeer = state.read!ushort;
                channel.namedConfirmed = state.read!bool;
                channel.creditPeer = state.read!ushort;
            }
        }
        auto caster = Caster.of(character);
        persistentAreas = readGroundAreas(caster, state);
        if (!state.empty)
            rituals.ritualChannelOwner = state.read!ulong;
        if (channel.spell !is null)
        {
            me.state.values.set!UNIT_CHANNEL_SPELL(channel.spell.id);
            me.state.values.set!UNIT_FIELD_CHANNEL_OBJECT(channel.target);
            me.flushPlayerChanges();
            if (channel.followingNamedCreature && channel.namedPeer)
                me.map.holdCasterReplica(me.state.guid, channel.namedPeer, cast(uint) channel.timer + 5_000, refresh: true);
            else if (const node = me.map.nodeOf(channel.target))
                me.map.holdCasterReplica(me.state.guid, node, cast(uint) channel.timer + 5_000, refresh: true);
        }
    }

    package(dmangos.world) void writeCastHandoff(ref ByteWriter writer)
    {
        import std.algorithm.comparison : max;
        import dmangos.plaindata : encode;

        const now = env.now();
        writer.put(cast(int) max(0L, (gcdReadyAt - now).total!"msecs"));
        foreach (deadline; cooldowns.schoolLockedUntil)
            writer.put(cast(int) max(0L, (deadline - now).total!"msecs"));
        ubyte[] state;
        GlobalCooldownHandoff[] additional;
        static if (isWotlk)
            additional = snapshotOtherGlobalCooldowns(now);
        if (generic.active || additional.length)
        {
            const snapshot = generic.active ? snapshotCast(generic) : CastHandoff.init;
            encode(state, snapshot);
            static if (isWotlk)
            {
                state ~= (generic.active ? generic.requestNumber : ubyte(0));
                if (additional.length)
                    encode(state, additional);
            }
        }
        writer.put(cast(uint) state.length);
        writer.putBytes(state);
    }

    package(dmangos.world) void readCastHandoff(ref ByteReader reader, int elapsed = 0)
    {
        import dmangos.plaindata : decode;

        const now = env.now();
        gcdReadyAt = now + (reader.read!int - elapsed).msecs;
        foreach (ref deadline; cooldowns.schoolLockedUntil)
            deadline = now + (reader.read!int - elapsed).msecs;
        auto state = reader.readBytes(reader.read!uint);
        static if (isWotlk)
            otherGlobalCooldowns = null;
        if (!state.length)
            return;
        CastHandoff snapshot;
        decode(state, snapshot);
        snapshot.remaining -= elapsed;
        generic = restoreCast(snapshot);
        if (generic.active)
            pushbacks = snapshot.pushbacks;
        static if (isWotlk)
            if (state.length) // older snapshots end after the cast
            {
                generic.requestNumber = state[0];
                state = state[1 .. $];
                if (state.length)
                {
                    GlobalCooldownHandoff[] additional;
                    decode(state, additional);
                    foreach (cooldown; additional)
                        if (cooldown.remaining > elapsed)
                            otherGlobalCooldowns[cooldown.category] = now + (cooldown.remaining - elapsed).msecs;
                }
            }
    }

    package(dmangos.world) const(ubyte)[] castRecoveryState()
    {
        import dmangos.serialization : serialize;

        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        writeCastHandoff(state);
        writeFlightHandoff(state);
        remoteSpells.writeReplicaImpacts(me.state.guid, state, departing: false);
        auto aura = activeRecoveryChannelAura();
        state.put(aura !is null);
        if (aura !is null)
        {
            state.put(channel.target);
            state.put(channel.timer);
            state.put(channel.costTimer);
            state.put(pushbacks);
            aura.saveState(state);
        }
        state.put(rituals.ritualChannelOwner != 0);
        if (rituals.ritualChannelOwner)
            writeRitualRecovery(state);
        const camera = cameraHandoffState();
        if (camera.guid)
        {
            state.put(channel.spell.id);
            state.put(channel.timer);
            state.put(channel.costTimer);
            state.put(pushbacks);
            state.put(camera.guid);
            serialize(state, camera);
        }
        return state.data;
    }

    package(dmangos.world) void restoreCastRecovery(ref ByteReader state, bool cameraFormat)
    {
        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        readCastHandoff(state, elapsed);
        if (!state.empty)
            readFlightHandoff(state);
        if (!state.empty)
            remoteSpells.readReplicaImpacts(me.state.guid, me.map.id, me.map.instanceId, state);
        if (!state.empty && state.read!bool)
            restorePeriodicChannel(state, elapsed);
        if (!state.empty && (!cameraFormat || state.read!bool))
            readRitualRecovery(state, elapsed);
        if (cameraFormat && !state.empty)
            readCameraRecovery(state, elapsed);
        if (generic.active)
            me.map.sendToWatchers(character, spellStartPacket(me.state.guid, generic.spell.id,
                cast(uint) max(0, generic.timer), generic.targets, generic.requestNumber,
                isWotlk ? generic.castItemGuid : 0,
                isWotlk ? ammoShown(character, env.worldData, generic.spell) : SpellAmmo.init), Yes.includeSelf);
    }

    private void readCameraRecovery(ref ByteReader state, int elapsed)
    {
        const spell = env.spellInfo(state.read!uint);
        const remaining = state.read!int - elapsed;
        const nextCost = state.read!int;
        const delays = state.read!uint;
        const target = state.read!ulong;
        if (spell is null || !target || remaining <= 0 || channel.spell !is null)
            return;
        channel.spell = spell;
        channel.target = target;
        restoreCameraHandoff(state);
        if (!cameraChannel())
        {
            channel.spell = null;
            return;
        }
        channel.timer = remaining;
        channel.costTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
        pushbacks = delays;
        channel.show();
    }

    private void writeRitualRecovery(ref ByteWriter state)
    {
        state.put(rituals.ritualChannelOwner);
        state.put(channel.spell.id);
        state.put(channel.target);
        state.put(channel.timer);
        state.put(channel.costTimer);
        state.put(pushbacks);
        state.putBytes(rituals.ritualPortalState());
    }

    private void readRitualRecovery(ref ByteReader state, int elapsed)
    {
        const owner = state.read!ulong;
        const spell = env.spellInfo(state.read!uint);
        const target = state.read!ulong;
        const remaining = state.read!int - elapsed;
        const nextCost = state.read!int;
        const delays = state.read!uint;
        if (!owner || spell is null || !target || remaining <= 0 || channel.spell !is null)
            return;
        channel.spell = spell;
        channel.target = target;
        if (owner == me.state.guid && !rituals.restoreRitualPortal(state))
        {
            channel.spell = null;
            return;
        }
        rituals.ritualChannelOwner = owner;
        channel.timer = remaining;
        channel.costTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
        pushbacks = delays;
        channel.show();
    }

    /// Channels whose timed effect runs on the caster can recover their periodic aura with the cast.
    package bool recoverableChannelAura(const ref SpellInfo spell)
    {
        import std.algorithm.comparison : among;

        enum uint channeled = 0x04, selfChanneled = 0x40;
        if (!(spell.attributesEx & (channeled | selfChanneled)))
            return false;
        foreach (i, effect; spell.effect)
            if (effect == SpellEffect.applyAura && spell.implicitTargetA[i] == ImplicitTarget.caster
                && (cast(AuraType) spell.casting.applyAuraName[i]).among(AuraType.periodicTriggerSpell,
                    AuraType.periodicEnergize, AuraType.obsModMana, AuraType.periodicHeal))
                return true;
        return false;
    }

    package(dmangos.world) Aura activeRecoveryChannelAura()
    {
        if (channel.spell is null || !recoverableChannelAura(*channel.spell))
            return null;
        return me.state.auras.find(channel.spell.id, me.state.guid);
    }

    private void restorePeriodicChannel(ref ByteReader state, int elapsed)
    {
        const target = state.read!ulong;
        const remaining = state.read!int - elapsed;
        const nextCost = state.read!int;
        const delays = state.read!uint;
        auto aura = Aura.loadState(state, &env.spellInfo);
        if (remaining <= 0 || aura.duration <= elapsed || channel.spell !is null || aura.spell is null
            || aura.caster != me.state.guid || !recoverableChannelAura(*aura.spell))
            return;
        aura.duration -= elapsed;
        foreach (i, period; aura.period)
            if (period > 0)
            {
                const next = aura.periodTimer[i] - elapsed;
                aura.periodTimer[i] = next > 0 ? next : period - (-next % period);
            }
        // The checkpointed slot may hold another aura's icon by now: the aura takes a free one as it is applied.
        aura.slot = noSlot;
        channel.spell = aura.spell;
        channel.target = target;
        channel.timer = remaining;
        channel.costTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
        pushbacks = delays;
        if (!auras.add(aura))
        {
            channel.spell = null;
            return;
        }
        channel.show();
    }

    private CastHandoff snapshotCast(const ref Casting c)
    {
        return CastHandoff(c.spell.id, me.map.id, me.map.instanceId, c.targets, c.timer, c.castTime,
            c.castItemEntry, c.castItemGuid, c.custom.values, c.custom.which, c.custom.alwaysHits,
            c.triggered, c.playerHandoff, c.custom.by is null ? 0 : c.custom.by.id, pushbacks);
    }

    private Casting restoreCast(const ref CastHandoff snapshot)
    {
        const spell = env.spellInfo(snapshot.spell);
        if (spell is null || snapshot.mapId != me.map.id || snapshot.instance != me.map.instanceId)
            return Casting.init;
        auto c = Casting(spell, snapshot.targets, snapshot.remaining, snapshot.itemEntry, snapshot.triggered, true);
        c.castItemGuid = snapshot.itemGuid;
        c.castTime = snapshot.total;
        c.playerHandoff = snapshot.playerHandoff;
        c.custom = CustomValues(snapshot.values, snapshot.which, snapshot.alwaysHits,
            env.spellInfo(snapshot.triggeredBy));
        return c;
    }

    package(dmangos.world) void writeFlightHandoff(ref ByteWriter writer)
    {
        import dmangos.plaindata : encode;
        import std.algorithm.searching : canFind;

        ubyte[] bytes;
        if (pendingHits.length || missileSpends.length || chargedModsUsed.length)
        {
            FlightHandoff state;
            state.mapId = me.map.id;
            state.instance = me.map.instanceId;
            const now = fleet.transportNow();
            foreach (ref hit; pendingHits)
            {
                auto saved = MissileHandoff(snapshotCast(hit.casting), now + cast(uint) hit.left, hit.bounce,
                    hit.target, cast(ubyte) hit.effect, hit.casting.persistentDone, hit.casting.gameObjectOrigin);
                foreach (target, mask; hit.casting.auraEffects)
                    saved.auraEffects ~= MissileHandoff.AuraMask(target, mask);
                state.hits ~= saved;
            }
            foreach (ref m; missileSpends)
            {
                auto saved = FlightHandoff.Spend(m.spell.id, m.triggered, null);
                foreach (aura; m.hadAtStart)
                    if (me.state.auras.list.canFind!(present => present is aura))
                        saved.auras ~= AuraIdentity(aura.spell.id, aura.caster);
                state.spends ~= saved;
            }
            foreach (ref used; chargedModsUsed)
                if (me.state.auras.list.canFind!(present => present is used.aura))
                    state.used ~= FlightHandoff.Used(used.spell, AuraIdentity(used.aura.spell.id, used.aura.caster));
            encode(bytes, state);
        }
        writer.put(cast(uint) bytes.length);
        writer.putBytes(bytes);
    }

    package(dmangos.world) void readFlightHandoff(ref ByteReader reader)
    {
        import dmangos.plaindata : decode;

        auto bytes = reader.readBytes(reader.read!uint);
        if (!bytes.length)
            return;
        FlightHandoff state;
        decode(bytes, state);
        if (state.mapId != me.map.id || state.instance != me.map.instanceId)
            return;
        const now = fleet.transportNow();
        foreach (ref saved; state.hits)
        {
            auto c = restoreCast(saved.cast_);
            if (c.spell is null || saved.effect >= c.spell.effect.length)
                continue;
            c.active = false;
            c.persistentDone = saved.persistentDone;
            c.gameObjectOrigin = saved.gameObjectOrigin;
            foreach (ref aura; saved.auraEffects)
                c.auraEffects[aura.target] = aura.mask;
            const remaining = cast(int)(saved.deadline - now);
            pendingHits ~= PendingHit(c.spell, saved.effect, saved.target, c, remaining, saved.bounce);
        }
        foreach (ref saved; state.spends)
            if (const spell = env.spellInfo(saved.spell))
            {
                Aura[] held;
                foreach (ref identity; saved.auras)
                    if (auto aura = me.state.auras.find(identity.spell, identity.caster))
                        held ~= aura;
                missileSpends ~= MissileSpend(spell, held, saved.triggered);
            }
        foreach (ref used; state.used)
            if (auto aura = me.state.auras.find(used.aura.spell, used.aura.caster))
                chargedModsUsed ~= ChargedModUse(aura, used.forSpell);
    }
}
