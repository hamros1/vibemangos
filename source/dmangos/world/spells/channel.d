/**
 * A player's channelled spell (`SPELL_ATTR_EX_IS_CHANNELED`, `_IS_SELF_CHANNELED`): what it channels and at whom,
 * for how long, its cost each second, a channel that follows a named creature across nodes, and its end, when its
 * auras on the target go with it unless it ran its full time. The casting part (`Spells`,
 * `dmangos.world.spells.spellhandlers`) starts it as a cast goes and ticks it; a move to another node carries it
 * (`Spells.writeChannelAndGroundHandoff`).
 */
module dmangos.world.spells.channel;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells : spellAttrEx2CanTargetDead;
import dmangos.world.spells.ids;
import dmangos.world.objects : UpdateValues;

/// Updates the spell and target shown for a creature or player's channel.
package(dmangos.world) void setChannelFields(ref UpdateValues values, uint spell, ulong target)
{
    import dmangos.protocol.updatefields : UNIT_CHANNEL_SPELL, UNIT_FIELD_CHANNEL_OBJECT;

    values.set!UNIT_CHANNEL_SPELL(spell);
    values.set!UNIT_FIELD_CHANNEL_OBJECT(target);
}

/// See the module documentation.
final class SpellChannel
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.objects.rituals : Rituals;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import std.algorithm.comparison : max;
    import dmangos.protocol.spell : channelStart, spellFailurePackets;
    import dmangos.world.character : Character;
    import dmangos.world.core.defines : knownPower, Power;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.creatures.pethandlers : spellEyesOfTheBeast, spellTameBeast;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.casting : powerHealth, SpellCastResult;
    import dmangos.world.spells.spellhandlers : Spells;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Melee melee;
        Pets pets;
        QuestLog quests;
        Rituals rituals;
    }
    private Spells spells;
    private WorldEnvironment env;
    private IdSource ids;

    ///
    this(Character me, Spells spells, WorldEnvironment env, IdSource ids)
    {
        this.me = me;
        this.character = me;
        this.spells = spells;
        this.env = env;
        this.ids = ids;
    }

package(dmangos.world):
    const(SpellInfo)* spell; /// the spell being channelled, if any
    ulong target;            /// whom (or what) it is channelled at
    int timer;               /// milliseconds it has left
    int totalTime;           /// milliseconds it lasts in all (3.3.5a's pushback is a share of it)
    int costTimer;           /// milliseconds to its next second's cost
    ulong object;            /// an object the next channel is at (a fishing bobber, a Far Sight spot)
    bool failed;             /// an effect of the spell being cast failed (not fishable): no channel

    // A channel at a named creature, which follows it as it moves between nodes' regions.
    package(dmangos.world.spells)
    {
        ushort creditPeer;           // the node that confirmed the channel's aura: its quest credit comes from there
        ulong namedSequence;         // the channel's token on the creature's aura
        bool followingNamedCreature;
        bool namedConfirmed;         // the creature's owner put the aura on
        ushort namedPeer;            // the node that owns the creature now
        int missingNamedTarget;      // milliseconds the creature has been out of sight
    }

    private const(SpellInfo)* last; // the channel that ended last (`targetOf`)

    /// `channelled` goes on for its duration at `at`: `MSG_CHANNEL_START`, and the caster's channel fields for
    /// everyone.
    void start(const(SpellInfo)* channelled, ulong at)
    {
        import dmangos.world.spells.casting : duration;

        const ms = spells.modDuration(channelled, duration(*channelled, env.clientData, me.state.level));
        if (ms <= 0)
            return;
        if (spell !is null)
            end(Yes.cancelled);
        spell = channelled;
        creditPeer = 0;
        followingNamedCreature = spells.remoteSpells.namedCreatureChannel(channelled) != noEffect;
        namedSequence = followingNamedCreature ? ids.nextGameplaySequence() : 0;
        namedConfirmed = false;
        namedPeer = 0;
        missingNamedTarget = 0;
        // Eyes of the Beast also applies an aura to the hunter. The channel follows the pet it controls.
        if (channelled.id == spellEyesOfTheBeast && pets.charmed !is null && pets.charmed is pets.ownPet)
            at = pets.charmed.guid;
        target = object ? object : at ? at : me.state.guid;
        object = 0;
        timer = totalTime = ms;
        costTimer = 1000;
        rituals.ritualChannelOwner = rituals.currentRitualOwner();
        if ((spells.fishing.bobber && spells.fishing.bobber == target)
                || (spells.persistentAreas.length && channelled.hasEffect(SpellEffect.persistentAreaAura))
                || spells.activeRecoveryChannelAura() !is null || rituals.ritualChannelOwner)
            pets.checkpointSummons(Yes.immediate);
        show();
        // Mind Vision (`SPELL_AURA_BIND_SIGHT`): the player sees through the channel's target while it lasts.
        foreach (j; 0 .. 3)
            if (channelled.effect[j] == SpellEffect.applyAura && channelled.casting.applyAuraName[j] == AuraType.bindSight
                    && target != me.state.guid)
                spells.seeFrom(target);
        if (spells.cameraChannel())
            pets.checkpointSummons(Yes.immediate);
    }

    /// The channel shown to the player's client, and in its fields to everyone.
    void show()
    {
        me.deliver(channelStart(me.state.guid, spell.id, cast(uint) timer));
        setChannelFields(me.state.values, spell.id, target);
        me.flushPlayerChanges();
    }

    /// `ms` of the channel pass: it follows a named creature, pays its cost, and ends when its time is up.
    void tick(int ms)
    {
        if (spell !is null && followingNamedCreature)
            followNamedTarget(ms);
        if (spell !is null)
            payCost(ms);
        if (spell !is null && (timer -= ms) <= 0)
            end(No.cancelled);
    }

    /**
     * What this player channels (or last channelled) `channelled` at; 0 if it is not that channel's. A channel's
     * last tick comes as it ends (Arcane Missiles' third missile): its target is still known.
     */
    ulong targetOf(const(SpellInfo)* channelled)
    {
        return channelled !is null && (spell is channelled || last is channelled) ? target : 0;
    }

    /// Whether the player channels `channelled` at `at` now.
    bool activeAt(const(SpellInfo)* channelled, ulong at)
    {
        return spell is channelled && target == at;
    }

    /// Node `peer`, which owns the named creature, put the channel's aura on it: the channel may give its credit.
    void remoteAccepted(const(SpellInfo)* channelled, ulong at, ushort peer)
    {
        if (activeAt(channelled, at) && namedPeer == peer)
        {
            creditPeer = peer;
            namedConfirmed = true;
        }
    }

    /// Whether the channel with token `sequence` is still `channelled` at `at`.
    bool namedActiveAt(const(SpellInfo)* channelled, ulong at, ulong sequence)
    {
        return sequence && sequence == namedSequence && activeAt(channelled, at);
    }

    /// The channel's auras on its target (and on the player) last `delay` milliseconds less, as it does.
    void shortenAuras(int delay)
    {
        if (auto copy = spells.remoteChannelTarget(spell, target))
            return spells.updateReplicaChannel(spell, copy, max(1, timer), namedSequence);
        if (auto creature = cast(Creature) me.map.findObject(target))
        {
            if (auto aura = creature.auras.find(spell.id, me.state.guid))
                if (aura.duration > 0 && (!namedSequence || aura.channelToken == namedSequence))
                    aura.duration = aura.duration > delay ? aura.duration - delay : 1;
        }
        else if (auto other = target == me.state.guid ? character : melee.playerOnMap(target))
            if (other.state !is null)
                if (auto aura = other.state.auras.find(spell.id, me.state.guid))
                    if (aura.duration > 0)
                    {
                        aura.duration = aura.duration > delay ? aura.duration - delay : 1;
                        other.auras.sendDuration(aura);
                    }
    }

    /**
     * The channel ends, at its time or cut short (`cancelled`: moving, `CMSG_CANCEL_CHANNELLING`, another cast),
     * when its auras on the target go with it.
     */
    void end(Flag!"cancelled" cancelled)
    {
        if (spell is null)
            return;
        const ended = spell;
        const checkpointedChannel = spells.activeRecoveryChannelAura() !is null || rituals.ritualChannelOwner
            || spells.cameraChannel();
        spell = null;
        rituals.ritualChannelOwner = 0;
        if (checkpointedChannel)
            pets.checkpointSummons(Yes.immediate);
        const canCredit = !followingNamedCreature || namedConfirmed;
        followingNamedCreature = false;
        namedConfirmed = false;
        const credit = creditPeer;
        creditPeer = 0;
        const channelToken = namedSequence;
        namedSequence = 0;
        last = cancelled ? null : ended;
        // At its end, a creature it charms is let go (a charmed creature's own time does not run: Mind Control's);
        // its other auras end as their time does (the last tick of Arcane Missiles, of Drain Life, with them).
        if (!cancelled)
            if (auto creature = cast(Creature) me.map.findObject(target))
                if (creature is pets.charmed)
                    if (auto aura = creature.auras.find(ended.id))
                        if (aura.caster == me.state.guid)
                        {
                            creature.loseAura(aura);
                            me.map.flushCreature(creature);
                        }
        if (cancelled)
        {
            if (auto copy = spells.remoteChannelTarget(ended, target))
                spells.updateReplicaChannel(ended, copy, 0, channelToken);
            if (auto creature = cast(Creature) me.map.findObject(target))
            {
                if (auto aura = creature.auras.find(ended.id, me.state.guid))
                    if (!channelToken || aura.channelToken == channelToken)
                    {
                        creature.loseAura(aura);
                        me.map.flushCreature(creature);
                    }
            }
            else if (target == me.state.guid)
            {
                if (auto aura = me.state.auras.find(ended.id))
                    auras.removeAura(aura);
            }
            else if (auto other = me.map.unit(target))
                other.auraRemovedBy(ended.id);
            // Its effects on the caster (Arcane Missiles' trigger, Mind Control's) go with it.
            if (target != me.state.guid)
                if (auto aura = me.state.auras.find(ended.id))
                    if (aura.caster == me.state.guid)
                        auras.removeAura(aura);
            foreach (packet; spellFailurePackets(me.state.guid, ended.id, SpellCastResult.interrupted))
                me.map.sendToWatchers(character, packet, Yes.includeSelf);
        }
        if (spells.fishing.bobber && !spells.fishing.bobberLooted)
            spells.fishing.removeBobber();
        rituals.ritualOver(); // a ritual's portal goes with its caster's channel
        // Tame Beast's twenty seconds are up: the beast is tamed.
        if (!cancelled && ended.id == spellTameBeast)
            pets.tameBeastChannelDone(target);
        if (!cancelled && target && canCredit)
            quests.rewardPlayerAndGroupAtCast(target, ended.id, credit); // a channel at a quest's creature or object
        // A channel cancelled: its spots go with it.
        if (cancelled && spells.persistentAreas.length)
        {
            import dmangos.world.spells.caster : Caster;
            import dmangos.world.spells.persistentareas : endPersistentAreas;

            auto caster = Caster.of(character);
            const count = spells.persistentAreas.length;
            endPersistentAreas(caster, spells.persistentAreas, ended);
            if (count != spells.persistentAreas.length)
                pets.checkpointSummons(Yes.immediate);
        }
        // Far Sight, Eagle Eye, Mind Vision: the camera comes back, the spot goes.
        spells.seeFrom(0);
        spells.removeFarSightSpot();
        me.deliver(imported!"dmangos.protocol.spell".channelUpdate(me.state.guid, 0));
        setChannelFields(me.state.values, 0, 0);
        me.flushPlayerChanges();
        if (!cancelled && channelToken)
            spells.remoteSpells.completeNamedChannel(me.map, me.map.unit(me.state.guid), target, ended, channelToken);
    }

    private void followNamedTarget(int diff)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        auto unit = me.map.unit(target);
        if (!unit)
            unit = spells.remoteChannelTarget(spell, target);
        if (!unit)
        {
            // Region handoffs briefly remove a replica before replacing it with the new owner's.
            if ((missingNamedTarget += diff) >= 1000)
                end(Yes.cancelled);
            return;
        }
        missingNamedTarget = 0;
        const at = unit.position, from = me.state.position;
        const reach = namedCreatureRange(*spell, env.clientData) + me.state.fighter.combatReach
            + unit.fighter.combatReach;
        const mayBeDead = (spell.attributesEx2 & spellAttrEx2CanTargetDead) != 0;
        if ((!unit.alive && !mayBeDead) || at.distanceSq(from) > reach * reach || !me.map.inLineOfSight(from, at))
            return end(Yes.cancelled);
        const peer = unit.node;
        if (peer == namedPeer)
            return;
        namedPeer = peer;
        creditPeer = 0;
        namedConfirmed = false;
        if (unit.node)
            spells.updateReplicaChannel(spell, unit, timer, namedSequence);
        else if (unit.creature !is null)
            if (auto aura = unit.creature.auras.find(spell.id, me.state.guid))
                namedConfirmed = aura.channelToken == namedSequence;
    }

    /**
     * A channel's cost each second (`ManaPerSecond`: Health Funnel's health), the caster's; one that costs health
     * the caster has no more of ends (CMaNGOS's `SpellAuraHolder::UpdateHolder`).
     */
    private void payCost(int ms)
    {
        const perSecond = cast(int)(spell.casting.manaPerSecond + spell.casting.manaPerSecondPerLevel * me.state.level);
        if (perSecond <= 0)
            return;
        for (costTimer -= ms; costTimer <= 0; costTimer += 1000)
        {
            if (spell.casting.powerType == powerHealth)
            {
                const health = me.state.values.health;
                if (health <= perSecond)
                {
                    end(Yes.cancelled);
                    break;
                }
                me.state.values.setHealth(health - perSecond);
            }
            else if (knownPower(spell.casting.powerType))
                me.state.modifyPower(cast(Power) spell.casting.powerType, -perSecond);
        }
        me.flushPlayerChanges();
    }
}
