/// A creature's channelled spells and what it carries to another node. Mixed into CreatureCasting.
module dmangos.world.creatures.castchannel;

mixin template CreatureCastChannel()
{
    import dmangos.world.spells.casting : isArcaneMissilesChannel;
    import dmangos.world.spells.channel : setChannelFields;

    private const(SpellInfo)* channelSpell;
    package(dmangos.world) int channelTimer;
    private ulong namedChannelSequence;
    private ushort namedChannelPeer;
    private int missingChannelTarget;
    private int missilePulsesRemaining;

    package(dmangos.world) @property bool hasCreatureChannel() const
    {
        return channelSpell !is null;
    }

    package void saveCreatureChannel(ref ByteWriter writer) const
    {

        writer.put(namedChannelSequence);
        writer.put(channelTimer);
        writer.put(missilePulsesRemaining);
        writer.put(cast(ushort)(namedChannelPeer ? namedChannelPeer : lore.node));
    }

    private int visualRenewalMs;

    package void loadCreatureChannel(ref imported!"dmangos.bytes".ByteReader reader, int transit)
    {
        import std.algorithm.comparison : max;

        namedChannelSequence = reader.read!ulong;
        const timer = reader.read!int;
        // The named target's aura advances off-node. A missile channel's own aura transfers with its caster.
        channelTimer = namedChannelSequence && timer >= 0 ? max(0, timer - max(0, transit)) : timer;
        visualRenewalMs = 0;
        missilePulsesRemaining = reader.read!int;
        namedChannelPeer = reader.read!ushort;
        channelSpell = lore.spellInfo(me.values.get!UNIT_CHANNEL_SPELL);
    }

    /// Restore spells that need this caster installed on its new map.
    package(dmangos.world) void resumeSpellHandoff(imported!"dmangos.world.core.map".Map map_)
    {
        import dmangos.bytes : ByteReader;

        if (groundHandoff_.length)
        {
            auto reader = ByteReader(groundHandoff_);
            groundHandoff_ = null;
            auto caster = spellCaster();
            persistentAreas_ = readGroundAreas(caster, reader);
        }
        if (!hasCreatureChannel)
            return;
        map_.trackCreatureCombat(me, inCombat);
        if (!namedChannelSequence)
            return; // Arcane Missiles launches from its restored periodic aura.
        namedChannelPeer = currentChannelPeer(map_, me.values.get!UNIT_FIELD_CHANNEL_OBJECT);
        map_.holdCasterReplica(me.guid, namedChannelPeer,
            cast(uint) imported!"std.algorithm.comparison".max(channelTimer, 0) + 5_000, refresh: true);
    }

    private ushort currentChannelPeer(imported!"dmangos.world.core.map".Map map_, ulong target)
    {

        if (map_.creatureAt(target) !is null)
            return 0;
        const node = map_.nodeOf(target);
        return node ? node : namedChannelPeer;
    }

    private bool beginCreatureChannel(const(SpellInfo)* spell, UnitRef target, bool named)
    {
        import dmangos.world.spells.casting : duration;
        import dmangos.world.spells : needsLineOfSight;

        auto caster = spellCaster();
        const ms = caster.modDuration(spell, duration(*spell, lore.clientData, caster.level));
        if ((ms <= 0 && !(ms < 0 && named && permanentNamedCreatureVisual(spell.id)))
            || (needsLineOfSight(*spell) && !world_.inLineOfSight(me.position, target.position)))
            return false;
        if (!me.spline.finalized)
            stopMoving(me, world_);
        if (channelRule(spell.id).facesTaunter) scriptFace(target.combatGuid, false);
        channelSpell = spell;
        channelTimer = ms;
        namedChannelSequence = named ? lore.nextGameplaySequence() : 0;
        namedChannelPeer = target.node;
        missingChannelTarget = 0;
        visualRenewalMs = namedVisualRenewalMs;
        missilePulsesRemaining = named ? 0 : ms / spell.casting.amplitude[hostileChannelPulse(*spell)];
        setChannelFields(me.values, spell.id, target.combatGuid);
        world_.flushCreature(me);
        world_.wake(me.guid);
        if (auto map_ = cast(imported!"dmangos.world.core.map".Map) world_)
            map_.trackCreatureCombat(me, inCombat);
        return true;
    }

    package(dmangos.world) void finishCreatureChannel(Flag!"cancelled" cancelled)
    {
        import dmangos.cluster.protocol : AreaDamage;
        import dmangos.world.spells.casting : SpellCastResult;
        import dmangos.protocol.spell : spellFailurePacket, spellFailurePackets;

        auto spell = channelSpell;
        if (spell is null)
            return;
        channelSpell = null;
        channelTimer = 0;
        missilePulsesRemaining = 0;
        const channelToken = namedChannelSequence;
        namedChannelSequence = 0;
        const guid = me.values.get!UNIT_FIELD_CHANNEL_OBJECT;
        setChannelFields(me.values, 0, 0);
        if (world_ is null)
            return;
        if (auto map_ = world_)
            map_.trackCreatureCombat(me, inCombat);
        if (cancelled)
        {
            if (!channelToken)
            {
                if (auto aura = me.auras.find(spell.id, me.guid))
                    if (aura.duration > 0) // an expiring aura is removed by the tick that found it
                        me.loseAura(aura);
                const pulse = hostileChannelPulse(*spell);
                if (pulse >= 0 && spell.implicitTargetA[pulse] == ImplicitTarget.enemy)
                    clearChannelTargetAura(world_.unit(guid), spell.id);
            }
            else if (auto target = world_.creatureAt(guid))
            {
                if (auto aura = target.auras.find(spell.id, me.guid))
                    if (aura.channelToken == channelToken)
                    {
                        target.loseAura(aura);
                        world_.flushCreature(target);
                    }
            }
            else if (auto map_ = world_)
                if (const peer = currentChannelPeer(map_, guid))
                    if (auto context = lore)
                        context.remoteSpells.sendReplicaSpell(map_, peer, spell,
                            AreaDamage(caster: me.guid, target: guid, spell: spell.id, map: map_.id,
                                instance: map_.instanceId, creatureCast: true, namedCreature: true,
                                channelled: true, channelUpdate: true, channelToken: channelToken));
            foreach (packet; spellFailurePackets(me.guid, spell.id, SpellCastResult.interrupted))
                world_.sendToObservers(me.guid, packet);
        }
        world_.flushCreature(me);
        if (!cancelled && channelToken)
            if (auto context = lore)
                if (auto map = world_)
                    context.remoteSpells.completeNamedChannel(map, map.unitOf(me), guid, spell, channelToken);
    }

    package(dmangos.world) void namedCreatureChannelRejected(ulong sequence)
    {
        if (sequence && sequence == namedChannelSequence)
            finishCreatureChannel(Yes.cancelled);
    }

    private void updateCreatureChannel(int diff)
    {
        const spell = channelSpell;
        if (spell is null)
            return;
        auto target = spellTarget(me.values.get!UNIT_FIELD_CHANNEL_OBJECT);
        const permanent = namedChannelSequence && permanentNamedCreatureVisual(spell.id);
        if (!permanent)
            channelTimer -= diff;
        if (!target)
        {
            if ((missingChannelTarget += diff) >= 1000 || (!permanent && channelTimer <= 0))
                finishCreatureChannel(Yes.cancelled);
            return;
        }
        missingChannelTarget = 0;
        if (!canMaintainCreatureChannel(spell, target, namedChannelSequence != 0)
            || (!namedChannelSequence && channelTimer > 0 && me.auras.find(spell.id, me.guid) is null))
            return finishCreatureChannel(Yes.cancelled);
        if (!namedChannelSequence)
            tickTargetChannel(spell, target);
        if (!hasCreatureChannel)
            return;
        if (!permanent && channelTimer <= 0)
            finishCreatureChannel(No.cancelled);
        else if (permanent)
        {
            const newPeer = target.node;
            if ((visualRenewalMs -= diff) <= 0 || newPeer != namedChannelPeer)
                renewCreatureVisual(spell, target, newPeer);
        }
        else if (namedChannelSequence)
        {
            const peer = target.node;
            if (peer && peer != namedChannelPeer)
                if (auto map = world_)
                    map.holdCasterReplica(me.guid, peer, cast(uint) channelTimer + 5000, refresh: true);
            namedChannelPeer = peer;
        }
    }

    /// An aura on the victim is driven by the channel, so only the NPC's owner can start damage ticks.
    private void tickTargetChannel(const(SpellInfo)* spell, UnitRef target)
    {
        const pulse = hostileChannelPulse(*spell);
        if (pulse < 0 || spell.implicitTargetA[pulse] != ImplicitTarget.enemy)
            return;
        if (auto auras = target.auraSet)
            if (channelTimer > 0 && auras.find(spell.id, me.guid) is null)
                return finishCreatureChannel(Yes.cancelled);
        const period = cast(int) spell.casting.amplitude[pulse];
        while (missilePulsesRemaining > 0 && channelTimer <= (missilePulsesRemaining - 1) * period)
            arcaneMissilesTick(spell, pulse);
    }

    private void clearChannelTargetAura(UnitRef target, uint spell)
    {
        if (auto auras = target.auraSet)
            if (auto aura = auras.find(spell, me.guid))
                if (aura.duration > 0)
                {
                    if (target.isPlayer)
                        target.session.auras.removeAura(aura);
                    else
                    {
                        target.creature.loseAura(aura);
                        world_.flushCreature(target.creature);
                    }
                }
    }

    private void renewCreatureVisual(const(SpellInfo)* spell, UnitRef target, ushort peer)
    {
        import dmangos.cluster.protocol : AreaDamage;

        visualRenewalMs = namedVisualRenewalMs;
        namedChannelPeer = peer;
        if (peer)
        {
            if (auto context = lore)
                context.remoteSpells.sendReplicaSpell(target.map, peer, spell,
                    AreaDamage(caster: me.guid, target: target.combatGuid, spell: spell.id, map: target.map.id,
                        instance: target.map.instanceId, creatureCast: true, namedCreature: true, channelled: true,
                        channelUpdate: true, channelToken: namedChannelSequence, auraMs: namedVisualLifetimeMs));
        }
        else if (auto aura = target.auraSet.find(spell.id, me.guid))
        {
            if (aura.channelToken == namedChannelSequence)
                aura.duration = namedVisualLifetimeMs;
        }
        else
            finishCreatureChannel(Yes.cancelled);
    }

    private bool canMaintainCreatureChannel(const(SpellInfo)* spell, UnitRef target, bool named)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange;
        import dmangos.world.spells : needsLineOfSight;
        const at = target.position, from = me.position;
        if ((!target.alive && !(spell.attributesEx2 & 1)) || (!me.spline.finalized && (spell.casting.channelInterruptFlags & 0x08))
            || (needsLineOfSight(*spell) && !world_.inLineOfSight(from, at)))
            return false;
        if (!named)
            return isMissileTarget(target) && creatureTargetInRange(spell, me.fighter, target.fighter, lore.clientData);
        const reach = namedCreatureRange(*spell, lore.clientData) + me.fighter.combatReach + target.fighter.combatReach;
        return at.distanceSq(from) <= reach ^^ 2;
    }

    private auto channelRule(uint id)
    {
        import dmangos.scripting.api : SpellRule;
        if (lore !is null)
            if (auto runtime = lore.scriptRuntime) return runtime.rule(id);
        return SpellRule.init;
    }

    private int hostileChannelPulse(const ref SpellInfo spell)
    {
        if (isArcaneMissilesChannel(spell)) return 0;
        const i = channelRule(spell.id).channelPulseEffect;
        if (i >= 0 && i < spell.effect.length && spell.effect[i] == SpellEffect.applyAura
            && spell.casting.applyAuraName[i] == AuraType.periodicTriggerSpell
            && spell.triggerSpell[i] && spell.casting.amplitude[i]) return i;
        return -1;
    }

    private bool isMissileTarget(UnitRef target)
    {
        return target && target.alive && target.combatGuid != me.guid
            && canAttack(relating, target.combatRelations(me.client), me.client);
    }

    /// A tick of the caster's Arcane Missiles aura uses the original channel target.
    package(dmangos.world) void arcaneMissilesTick(const(SpellInfo)* spell, size_t effect)
    {
        if (spell != channelSpell || namedChannelSequence || effect != hostileChannelPulse(*spell) || missilePulsesRemaining <= 0)
            return;
        --missilePulsesRemaining;
        if (auto target = spellTarget(me.values.get!UNIT_FIELD_CHANNEL_OBJECT))
        {
            if (!canMaintainCreatureChannel(spell, target, named: false))
                return finishCreatureChannel(Yes.cancelled);
            if (channelRule(spell.id).facesTaunter)
            {
                const taunter = tauntedBy();
                scriptFace(taunter ? taunter : target.combatGuid, false);
            }
            if (const pulse = lore.spellInfo(spell.triggerSpell[effect]))
            {
                auto caster = spellCaster();
                caster.castTriggered(pulse, target.combatGuid);
            }
        }
    }
}
