/// A player's summoned totems, their slots and their weapon enchantment pulses. Mixed into Pets.
module dmangos.world.creatures.pettotems;

package mixin template PetTotems()
{
    /// `SPELL_EFFECT_SUMMON_TOTEM` by this player (`dmangos.world.spells.spawning.summonTotem`): the one in its slot goes,
    /// the new one is kept in it.
    package(dmangos.world) void summonTotem(const(SpellInfo)* spell, size_t i, int value)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.spawning;

        enum uint slotFirst = 87;
        const effect = spell.effect[i];
        const slot = effect >= slotFirst && effect < slotFirst + 4 ? effect - slotFirst : uint.max;
        if (slot != uint.max)
            unsummonTotem(slot);
        auto caster = Caster.of(character);
        auto totem = dmangos.world.spells.spawning.summonTotem(caster, spell, i, value, slot);
        if (totem is null)
            return;
        if (slot != uint.max)
        {
            totemStands(slot, totem);
            static if (isTbc) // the totem bar
            {
                import dmangos.world.spells.casting : duration;

                const ms = spells.modDuration(spell, duration(*spell, env.clientData, me.state.level));
                me.deliver(totemCreated(cast(ubyte) slot, totem.guid,
                    ms > 0 ? ms : 0, spell.id));
            }
        }
        else
            loneTotem = totem.guid;
        checkpointSummons(Yes.immediate);
    }

    /// 2.4.3: the player right-clicks a totem away (CMaNGOS-tbc `HandleTotemDestroyed`).
    @Handles(Opcode.CMSG_TOTEM_DESTROYED, WorldState.inWorld)
    void handleTotemDestroyed(const ClientByte request)
    {
        unsummonTotem(request.value);
    }

    /// The totem in `slot` goes.
    private void unsummonTotem(uint slot)
    {
        if (slot >= totems.length || !totems[slot])
            return;
        forgetTotem(totems[slot]);
        totems[slot] = 0;
    }

    /**
     * 2.4.3's `SPELL_EFFECT_DESTROY_ALL_TOTEMS` (Totemic Call: "Returns your totems to the earth, giving you $s1% of the
     * mana required to cast each totem destroyed"): each totem in a slot goes, and `percent` of its spell's cost comes
     * back.
     */
    package(dmangos.world) void destroyAllTotems(int percent)
    {
        import dmangos.world.core.defines : Power;
        import dmangos.protocol.updatefields : UNIT_CREATED_BY_SPELL;

        int refund;
        foreach (slot; 0 .. totems.length)
            if (totems[slot])
            {
                if (auto totem = me.map.creatureAt(totems[slot]))
                    if (const spell = env.worldData.spells.spell(totem.values.get!UNIT_CREATED_BY_SPELL))
                        if (spell.casting.powerType == Power.mana)
                            refund += spells.costOf(*spell) * percent / 100;
                unsummonTotem(cast(uint) slot);
            }
        if (refund > 0)
            me.state.modifyPower(Power.mana, refund);
    }

    /// Every totem goes (the owner dies, leaves the map, logs out).
    package(dmangos.world) void unsummonTotems()
    {
        foreach (slot; 0 .. totems.length)
            unsummonTotem(cast(uint) slot);
        forgetTotem(loneTotem); // (none: nothing)
        loneTotem = 0;
    }

    private void forgetTotem(ulong guid)
    {
        if (auto totem = me.map.creatureAt(guid))
            totem.unsummon(me.map); // (its script hears: Sentry Totem's sight on its shaman goes)
        foreach (key; totemTickAt.keys)
            if (key.totem == guid)
                totemTickAt.remove(key);
    }

    private ulong loneTotem; /// a totem of no slot

    /// Each tick: its active totems cast at its enemies (`dmangos.world.spells.spawning.totemsAct`).
    package(dmangos.world) void updateTotems()
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.spawning : totemsAct;

        auto mine = ownTotems();
        if (!mine.length)
            return;
        auto caster = Caster.of(character);
        totemsAct(caster, mine);
    }

    /**
     * Each tick: a totem's aura that casts a spell now and then (`SPELL_AURA_PERIODIC_TRIGGER_SPELL`), whose ticks the
     * totem itself has no caster to do: at each of its periods the totem casts it (Fire Nova Totem's nova, Magma
     * Totem's fire, Earthbind Totem's slow, the cleansing totems'). One that enchants a held item (Flametongue Totem,
     * Windfury Totem: `SPELL_EFFECT_ENCHANT_HELD_ITEM`) gives it to the main hand weapon of each party member within
     * the spell's radius, for two periods: it lasts while they stay near (the tooltips: "enchants all party members'
     * main-hand weapons ... if they are within 20 yards").
     */
    package(dmangos.world) void updateTotemEnchants()
    {
        import core.time : msecs;
        import dmangos.world.creatures.eventai : castTriggered;
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells : SpellEffect;
        import dmangos.world.spells.wotlktotems : earthbindPulse;

        const now = env.now();
        bool initializedPulse;
        foreach (totem; ownTotems())
            foreach (aura; totem.auras.list)
                foreach (k; 0 .. 3)
                {
                    if (!(aura.effects & (1 << k)) || aura.type(k) != AuraType.periodicTriggerSpell)
                        continue;
                    const trigger = env.worldData.spells.spell(aura.spell.triggerSpell[k]);
                    const period = aura.period[k];
                    if (trigger is null || period <= 0)
                        continue;
                    const key = TotemTick(totem.guid, aura.spell.id);
                    if (const at = key in totemTickAt)
                    {
                        if (*at > now)
                            continue;
                    }
                    else if (!trigger.hasEffect(SpellEffect.enchantHeldItem))
                    {
                        totemTickAt[key] = now + period.msecs; // its first tick a period after it stands
                        initializedPulse = true;
                        earthbindPulse(totem, trigger, me.state.auras.list, env.worldData.spells, first: true);
                        continue;
                    }
                    totemTickAt[key] = now + period.msecs;
                    if (!trigger.hasEffect(SpellEffect.enchantHeldItem))
                    {
                        totem.ai.castSpell(trigger, totem.guid, castTriggered);
                        earthbindPulse(totem, trigger, me.state.auras.list, env.worldData.spells, first: false);
                        continue;
                    }
                    foreach (i; 0 .. 3)
                        if (trigger.effect[i] == SpellEffect.enchantHeldItem)
                            applyTotemWeaponPulse(totem, aura.spell.id, k, trigger, i, period * 2);
                }
        if (initializedPulse)
            checkpointSummons();
    }

    private MonoTime[TotemTick] totemTickAt; // a totem's aura -> when it ticks again

    private static struct TotemTick { ulong totem; uint spell; }

    private void applyTotemWeaponPulse(Creature totem, uint aura, size_t auraEffect,
        const(SpellInfo)* spell, size_t effect, uint ms)
    {
        import dmangos.cluster.protocol : TotemWeaponEnchant;
        import dmangos.world.character.player : DeathState;
        import dmangos.world.spells.casting : radius;

        const reach = radius(*spell, effect, env.clientData);
        const at = totem.position;
        bool near(Position where)
        {
            return at.distanceSq(where) <= reach * reach;
        }
        const enchantment = cast(uint) spell.miscValue[effect];
        if (near(me.state.position))
            enchanting.enchantWeaponFromTotem(enchantment, ms);
        auto group = groups.of(me.state.guid);
        if (group is null)
            return;
        foreach (ref member; group.members)
        {
            if (member.guid == me.state.guid || group.subGroupOf(member.guid) != group.subGroupOf(me.state.guid))
                continue;
            if (auto local = players.onlinePlayer(member.guid))
            {
                if (local.state !is null && local.map is me.map && local.state.deathState == DeathState.alive
                    && !local.dueling.duelingWith(me.state.guid) && near(local.state.position))
                    local.enchanting.enchantWeaponFromTotem(enchantment, ms);
            }
            else if (cluster.sendTotemWeaponEnchant !is null)
                if (auto mirror = me.map.observedUnit(member.guid))
                    if (near(mirror.position))
                    {
                        const pulse = TotemWeaponEnchant(totem.guid, me.state.guid, member.guid,
                            group.id, aura, me.map.id, me.map.instanceId, fleet.transportNow() + ms,
                            cast(ubyte) auraEffect, cast(ubyte) effect);
                        cluster.sendTotemWeaponEnchant(mirror.node, pulse);
                    }
        }
    }

    /// The player's totems out.
    package(dmangos.world) Creature[] ownTotems()
    {
        Creature[] found;
        foreach (guid; totems[] ~ loneTotem)
            if (guid)
                if (auto c = cast(Creature) me.map.findObject(guid))
                    if (c.alive)
                        found ~= c;
        return found;
    }

    package(dmangos.world) ulong[4] totems; /// the totem in each slot (fire, earth, water, air); 0 if none
}
