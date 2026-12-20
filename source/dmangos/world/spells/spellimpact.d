/// Resolves a player cast after it goes off, including effects handled by other nodes. Mixed into Spells.
module dmangos.world.spells.spellimpact;

package mixin template PlayerSpellImpact()
{
    /// What a cast keeps between the phases of `go` (each phase's own notes say what it fills).
    private static struct GoState
    {
        import dmangos.world.combat.unit : UnitRef;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.spells.ids : ImplicitTarget;

        const(SpellInfo)* spell;
        Casting c;
        // `checkGo`: the remote drain, the named creature a channel is aimed at.
        UnitRef drain;
        size_t namedChannel;
        UnitRef recipient;
        uint recipientEntry;
        uint channelExclusions;
        UnitRef remoteChannel;
        // `payForCast`:
        MonoTime now;
        int paid; // the power it cost: most of it back for each target it missed (`DISCOUNT_POWER_ON_MISS`)
        bool cooldownStarted;
        SpellRunes runesShown; // ditto: the runes it spent, for the spell go
        // An object-only spell whose placement is saved first (`commitWildObjectCast`) pays once it is saved: a
        // failed save leaves its cooldown, power, reagents and item untouched.
        bool wildObjectOnly;
        // `findNamedCreatures`:
        size_t namedEffect;
        const(uint)[] entries;
        ImplicitTarget namedShape;
        float namedRange;
        bool routeNamed;
        Position namedCenter;
        bool hasNamedCenter;
        UnitRef[] scripted;
        bool namedDestination;
        // `pickTargets`: the targets of each effect, and whether each hostile one is hit.
        TargetResult[] results;
        RemotePartyHeal[] remoteHeals;
        RemoteAreaDamage[] remoteDamage;
        const(SpellJump)[] spellChain;
        uint[ulong] bounceOf;
        SpellMissInfo[ulong] missOf;
        Creature[] reflectedByCreatures; // the creatures that send it back (their reflect), once its effects are done
        ulong[][3] effectTargets;
        Position objectDestination;
        bool hasObjectDestination;
        // `applyEffects`:
        Aura[] chargedAtStart; // the modifiers with charges it has now: those that may be spent by it
        size_t pendingBefore;
    }

    /**
     * The cast goes: checked again, its cooldowns started, its cost taken, the hits rolled, everyone
     * around shown, and the effects done on each target hit.
     */
    SpellCastResult go(Casting c)
    {
        auto s = GoState(spell: c.spell, c: c);
        const checked = checkGo(s);
        if (checked != SpellCastResult.ok)
            return checked;
        s.now = env.now();
        s.wildObjectOnly = s.spell.effect[0] == SpellEffect.summonObjectWild && s.spell.effect[1] == SpellEffect.none
            && s.spell.effect[2] == SpellEffect.none && s.spell.casting.speed <= 0;
        if (!s.c.triggered && !s.wildObjectOnly)
            payForCast(s);
        pickTargets(s);
        scriptHooks.chooseDestination(s.spell, s.c.targets); // (a cast aimed at a place: where its script has it)
        const committed = commitCast(s);
        if (committed != SpellCastResult.ok)
            return committed;
        showCast(s);
        // A finishing move uses the combo points (its values, its duration), spent once it is done unless it
        // missed an enemy (CMaNGOS's `Spell::finish`).
        // (a cast within it, a proc's, leaves the finisher's as it was)
        const outerCombo = combo.spending;
        combo.spending = !s.c.triggered && ComboPoints.usedBy(*s.spell) ? combo.points : 0;
        scope (exit)
            combo.spending = outerCombo;
        applyEffects(s);
        goOnChanneling(s);
        finishCast(s);
        return SpellCastResult.ok;
    }

    /// `go`'s first phase: the cast checked again, with the named creature a channel is aimed at; a failure shown.
    private SpellCastResult checkGo(ref GoState s)
    {
        import dmangos.world.spells.scripttargets : namedCreatureEntry;

        with (s)
        {
            drain = c.triggered ? UnitRef.init : remoteLeechTarget(spell, c.targets.unit);
            namedChannel = c.triggered ? noEffect : remoteSpells.namedCreatureChannel(spell);
            recipient = namedChannel == noEffect ? UnitRef.init
                : targeting.scriptTargetNear(spell, remoteSpells.namedCreatureEntries(spell, namedChannel), cluster.sendAreaDamage !is null);
            recipientEntry = recipient ? namedCreatureEntry(recipient) : 0;
            channelExclusions = recipient ? scripting.scriptTargetExclusions(spell.id, recipientEntry) : 0;
            remoteChannel = recipient.node ? recipient : drain;
            auto result = checks.checkCast(spell, c.targets, c.triggered ? Yes.triggered : No.triggered, c.castItemEntry, No.starting, drain,
                (c.playerHandoff || drain) ? Yes.playerHandoff : No.playerHandoff);
            if (result == SpellCastResult.ok && namedChannel != noEffect)
            {
                if (!recipient)
                    result = SpellCastResult.badTargets;
                else if (!me.map.inLineOfSight(me.state.position, recipient.position))
                    result = SpellCastResult.lineOfSight;
            }
            if (result != SpellCastResult.ok)
            {
                if (!c.triggered)
                {
                    foreach (packet; spellFailurePackets(me.state.guid, spell.id, result, castRequestNumber(c)))
                        me.map.sendToWatchers(character, packet, Yes.includeSelf);
                    deliverCastResult(spell.id, result, spell, castRequestNumber(c));
                }
                return result;
            }
        }
        return SpellCastResult.ok;
    }

    /// `go`'s cost: the cooldowns started, the power and reagents taken, a cast item used.
    private void payForCast(ref GoState s)
    {
        import dmangos.rules : rules;
        import dmangos.world.creatures.pethandlers : soulShard;

        with (s)
        {
            // The cooldowns start: the item's, else the spell's; one that starts on an event (Presence of Mind,
            // Nature's Swiftness: `SPELL_ATTR_COOLDOWN_ON_EVENT`) when its aura ends (`cooldownEvent`), the spell
            // held in use until then.
            enum uint cooldownOnEvent = 0x02000000;
            if (spell.attributes & cooldownOnEvent && !gmSession.cooldownCheat)
            {
                cooldowns.heldForEvent[spell.id] = c.castItemEntry;
                cooldowns.spellReadyAt[spell.id] = MonoTime.max;
            }
            else
                cooldownStarted = cooldowns.start(spell, c.castItemEntry, now);
            // The power and reagents taken, and an item used up (`spellcharges` -1: one use).
            if (c.castItemEntry == 0)
            {
                const cost = costOf(*spell);
                paid = cost;
                if (cost > 0 && spell.casting.powerType == powerHealth)
                {
                    // Health as the power: taken as it is, no damage (`Spell::TakePower`); there was more.
                    const health = me.state.values.health;
                    me.state.values.setHealth(health > cost ? health - cost : 1);
                    paid = 0;
                }
                else if (cost > 0 && knownPower(spell.casting.powerType))
                {
                    me.state.modifyPower(cast(Power) spell.casting.powerType, -cost);
                    if (spell.casting.powerType == Power.mana)
                        me.state.manaSpent(); // the five-second rule
                }
                foreach (i, reagent; spell.reagents)
                    if (reagent > 0 && spell.casting.reagentCount[i] && !reagentsKept(me.state.auras, spell))
                    {
                        const count = spell.casting.reagentCount[i];
                        const left = me.state.inventory.destroyCount(reagent, count);
                        static if (rules.taxiDismissesPets)
                            if (reagent == soulShard)
                                c.soulShardsSpent += count - left;
                    }
            }
            else
                itemUse.takeCastItem(c.castItemEntry, c.castItemGuid); // its charges, and the item if used up
            me.flushInventory();
        }
    }

    /// Whether a target is seen by this player (a quest's spawn may not be).
    private bool questVisible(ulong guid) { return me.map.questSpawnVisible(me.state, guid); }

    package(dmangos.world.spells) bool namedSummonDestination(const(SpellInfo)* spell, out Position at)
    {
        foreach (i; 0 .. 3)
        {
            if (spell.effect[i] != SpellEffect.activateObject)
                continue;
            const shape = remoteSpells.namedGameObjectRouting(spell, i);
            if (shape != ImplicitTarget.gameobjectScriptNearCaster)
                continue;
            Position center;
            const objects = remoteSpells.namedGameObjectTargets(me.map, spell, i, shape, me.state.position, center,
                &questVisible);
            if (objects.length)
                return me.map.positionOf(objects[0], at);
        }
        return false;
    }

    /// The script-named creatures a cast reaches (`go`): their shape, center and those found.
    private void findNamedCreatures(ref GoState s)
    {
        import dmangos.world.spells.damage : namedCreatureShape;
        import dmangos.world.spells.scripttargets : namedCreatureCenter, spellCone, namedCreatureRadius,
            namedCreaturesInArea, nearestNamedCreature;

        with (s)
        {
            namedEffect = remoteSpells.namedCreatureRouting(spell);
            entries = remoteSpells.namedCreatureEntries(spell, namedEffect);
            c.gameObjectOrigin = me.state.position;
            namedShape = namedEffect != noEffect ? namedCreatureShape(*spell, namedEffect) : ImplicitTarget.none;
            namedRange = namedEffect != noEffect ? namedCreatureRadius(*spell, namedEffect, env.clientData) : 0;
            routeNamed = cluster.sendAreaDamage !is null;
            if (namedShape == ImplicitTarget.unitScriptNearCaster)
            {
                namedCenter = me.state.position;
                if (auto near = nearestNamedCreature(me.map, namedCenter, namedRange, entries, 0, routeNamed, &questVisible,
                    env.worldData.spellScriptDeadTargets.get(spell.id, null)))
                    scripted = [near];
            }
            else if (namedShape != ImplicitTarget.none)
            {
                hasNamedCenter = namedCreatureCenter(*spell, namedEffect, env.clientData, me.map.id,
                    me.state.position, spell.id in env.worldData.spellTargets, &c.targets, namedCenter);
                if (hasNamedCenter)
                    scripted = namedCreaturesInArea(me.map, namedCenter, namedRange, entries, routeNamed,
                        spell.casting.maxAffectedTargets, namedShape, spellCone(env.worldData, spell.id), &questVisible,
                        env.worldData.spellScriptDeadTargets.get(spell.id, null));
            }
            namedDestination = namedShape == ImplicitTarget.enumUnitsScriptAoeAtDestLoc && hasNamedCenter;
        }
    }

    /// `go`'s targets: each effect's, each hostile one's hit rolled.
    private void pickTargets(ref GoState s)
    {
        findNamedCreatures(s);
        const rule = scripts.rule(s.spell.id);
        Position at;
        if (rule.summonAtNamedObject && namedSummonDestination(s.spell, at))
        {
            s.c.targets.mask |= TargetFlags.destLocation;
            s.c.targets.dest = [at.x, at.y, at.z];
        }
        foreach (i; 0 .. 3)
        {
            if (s.spell.effect[i] == SpellEffect.none || scriptHooks.effectFails(s.spell, i, rule.effectChances[i]))
                continue;
            if (s.remoteChannel)
                continue; // The channel's aura is installed on its target after the caster starts the channel.
            ulong[] targets;
            bool remoteArea;
            if (s.c.triggered && s.c.targets.unit && (rule.explicitTargetEffects & (1u << i)))
                targets = [s.c.targets.unit];
            else if (!targetsOf(s, i, targets, remoteArea))
                continue;
            rollHits(s, i, targets, remoteArea);
            if (cluster.sendPartyHeal !is null)
                collectPartyHeals(s.spell, i, s.remoteHeals);
        }
    }

    /// The targets of effect `i` (`go`), by its implicit target; false if it has none (nothing is rolled for it).
    /// `remoteArea`: a hostile area whose targets on other nodes are hit there.
    private bool targetsOf(ref GoState s, size_t i, out ulong[] targets, out bool remoteArea)
    {
        import dmangos.world.spells.damage : isHostileAreaEffect, namedCreatureShape;

        // `TARGET_FLAG_UNIT`, `_UNIT_ENEMY`, `_UNIT_ALLY`, `_CORPSE_ENEMY`, `_UNIT_DEAD`, `_CORPSE_ALLY`: a spell's
        // `Targets` that let the client name a unit.
        enum uint unitTargetFlags = 0x0002 | 0x0080 | 0x0100 | 0x0200 | 0x0400 | 0x8000;
        with (s)
        {
            const a = spell.implicitTargetA[i];
            const objectShape = remoteSpells.namedGameObjectRouting(spell, i);
            remoteArea = !c.castTime && cluster.sendAreaDamage !is null
                && !(c.targets.mask & TargetFlags.sourceLocation) && isHostileAreaEffect(*spell, i);
            const area = spell.effect[i] == SpellEffect.persistentAreaAura ? null
                : targeting.areaTargets(spell, i, c.targets, remoteArea);
            if (spell.effect[i] == SpellEffect.persistentAreaAura) // SPELL_EFFECT_PERSISTENT_AREA_AURA: once, whoever stands there
                targets = [me.state.guid];
            else if (namedChannel != noEffect)
            {
                if (!(channelExclusions & (1u << i)))
                    targets = [recipient.combatGuid];
            }
            else if (objectShape != ImplicitTarget.none)
            {
                Position center;
                targets = remoteSpells.namedGameObjectTargets(me.map, spell, i, objectShape, c.gameObjectOrigin, center, &questVisible);
                if (objectShape == ImplicitTarget.enumGameobjectsScriptAoeAtDestLoc && targets.length)
                {
                    objectDestination = center;
                    hasObjectDestination = true;
                }
            }
            else if (area.length || targeting.isAreaTarget(spell, i))
                targets = scriptHooks.pickTargets(spell, i, area.dup); // an area, a cone, the party
            else if (a == ImplicitTarget.none && spell.casting.implicitTargetB[i] == ImplicitTarget.none
                    && c.targets.unit && (spell.casting.targets & unitTargetFlags))
                targets = [c.targets.unit]; // no implicit target: the one the client named, as its `Targets` let it
                                            // (CMaNGOS's `FillFromTargetFlags`: a resurrection at a dead player)
            else if (a == ImplicitTarget.caster || a == ImplicitTarget.none)
                targets = [me.state.guid];
            else if (a == ImplicitTarget.unitCasterPet) // TARGET_UNIT_CASTER_PET: Mend Pet, Health Funnel, Dark Pact
            {
                if (pets.ownPet is null || !pets.ownPet.alive)
                    return false;
                targets = [pets.ownPet.guid];
            }
            else if (a == ImplicitTarget.enemy || a == ImplicitTarget.unit || a == ImplicitTarget.friend)
                targetsAtUnit(s, i, a, targets);
            else if (a == ImplicitTarget.unitRaid || a == ImplicitTarget.unitFriendChainHeal)
            {
                if (!targetsAtFriendlyUnit(s, i, a, targets))
                    return false;
            }
            else if (a == ImplicitTarget.gameObject || a == ImplicitTarget.gameObjectItem)
            {
                if (!c.targets.gameObject && !(a == ImplicitTarget.gameObjectItem && c.targets.item))
                    return false;
                targets = [c.targets.gameObject ? c.targets.gameObject : me.state.guid]; // an item: the caster's own
            }
            else if (isWotlk && spell.isChannelled && spell.casting.applyAuraName[i] == AuraType.modPossess
                && namedCreatureShape(*spell, i) == ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
            {
                const entries = context.spellScriptTargets(spell.id);
                const candidate = targeting.scriptTargetNear(spell, entries, acrossNodes: false);
                if (!candidate)
                    return false;
                c.targets.unit = candidate.combatGuid;
                targets = [c.targets.unit];
            }
            else if (namedShape != ImplicitTarget.none && namedCreatureShape(*spell, i) == namedShape)
                targetsByCreatureName(s, i, targets);
            else if (isWotlk && a == ImplicitTarget.locationUnitPosition && scripting.spellScript(spell.id)
                && namedCreatureShape(*spell, i) == ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
                return targeting.namedAtDestination(spell, i, c.targets,
                    context.spellScriptTargets(spell.id, i), targets);
            else if (a == ImplicitTarget.unitScriptNearCaster)
                return targeting.namedNear(spell, context.spellScriptTargets(spell.id, i),
                    context.spellScriptTargets(spell.id).length > 0, targets);
            else // 61 (the Greater Blessings) its raid of the target's class; others not yet: the caster stands in
                targets = a == ImplicitTarget.unitRaidAndClass ? targeting.classRaid(spell, i, c.targets.unit) : [me.state.guid];
        }
        return true;
    }

    /// The named unit, and any jumps of an enemy-targeted cast.
    private void targetsAtUnit(ref GoState s, size_t i, ImplicitTarget a, out ulong[] targets)
    {
        import dmangos.world.spells.damage : isHostileChainEffect, spellJumpRadius;

        with (s)
        {
            targets = [c.targets.unit ? c.targets.unit : me.state.guid];
            if (targeting.jumpsOf(spell, i) > 1 && a == ImplicitTarget.enemy)
            {
                const chainDamage = isHostileChainEffect(*spell, i);
                const chain = targeting.chainTargets(targets[0], targeting.jumpsOf(spell, i) - 1, chainDamage);
                if (chainDamage)
                    spellChain = chain;
                foreach (j; 1 .. chain.length)
                {
                    const bounce = chain[j];
                    if (!bounce.peer)
                    {
                        targets ~= bounce.target;
                        if (chainDamage)
                            bounceOf[bounce.target] = cast(uint) j;
                        continue;
                    }
                    const previous = chain[j - 1];
                    const at = previous.position;
                    auto hit = AreaDamage(caster: me.state.guid, target: bounce.target, spell: spell.id,
                        effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId, previous: previous.target,
                        x: at.x, y: at.y, z: at.z, radius: spellJumpRadius);
                    remoteDamage ~= RemoteAreaDamage(bounce.peer, hit, cast(uint) j);
                }
            }
        }
    }

    /// The unit a helpful spell can reach, and any of its Chain Heal jumps.
    private bool targetsAtFriendlyUnit(ref GoState s, size_t i, ImplicitTarget a, out ulong[] targets)
    {
        import dmangos.world.spells.damage : isChainHealEffect, spellJumpRadius;

        with (s)
        {
            // TARGET_UNIT_RAID, TARGET_UNIT_FRIEND_CHAIN_HEAL: the target if it may be helped, grouped or not
            // (CMaNGOS's `CanAssistSpell`: Power Word: Shield, Healing Wave at any friend); Chain Heal jumps on
            // to the most hurt friends near.
            const target = c.targets.unit ? c.targets.unit : me.state.guid;
            if (target != me.state.guid && !targeting.assistable(target)
                && !(reachesTheDead(*spell) && targeting.assistableBody(target))) // (Raise Ally: a dead one)
                return false;
            targets = [target];
            if (a == ImplicitTarget.unitFriendChainHeal && spell.casting.chainTarget[i] > 1)
            {
                const chainHeal = isChainHealEffect(*spell, i);
                auto group = chainHeal ? groups.of(me.state.guid) : null;
                if (group !is null && !group.isMember(target))
                    group = null;
                const chain = targeting.friendlyChainTargets(target, spell.casting.chainTarget[i] - 1, group);
                if (chainHeal)
                    spellChain = chain;
                foreach (j; 1 .. chain.length)
                {
                    const bounce = chain[j];
                    if (!bounce.peer)
                    {
                        targets ~= bounce.target;
                        if (chainHeal)
                            bounceOf[bounce.target] = cast(uint) j;
                        continue;
                    }
                    const previous = chain[j - 1];
                    const at = previous.position;
                    const heal = PartyHeal(caster: me.state.guid, target: bounce.target, spell: spell.id,
                        effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId, group: group.id,
                        previous: previous.target, x: at.x, y: at.y, z: at.z, radius: spellJumpRadius);
                    remoteHeals ~= RemotePartyHeal(bounce.peer, heal, cast(uint) j);
                }
            }
        }
        return true;
    }

    /// Applies a named area to local creatures and sends the matching effect to their owner when needed.
    private void targetsByCreatureName(ref GoState s, size_t i, out ulong[] targets)
    {
        import dmangos.world.spells.damage : databaseSpellEffect;
        import dmangos.world.spells.scripttargets : namedCreatureEntry;

        with (s)
        {
            foreach (creature; scripted)
            {
                const entry = namedCreatureEntry(creature);
                if (scripting.scriptTargetExclusions(spell.id, entry) & (1u << i))
                    continue;
                if (!creature.node)
                    targets ~= creature.combatGuid;
                else if (i == remoteSpells.namedCreatureEffectFor(spell, namedEffect, entry))
                {
                    auto hit = AreaDamage(caster: me.state.guid, target: creature.combatGuid, spell: spell.id,
                        effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId,
                        x: namedCenter.x, y: namedCenter.y, z: namedCenter.z,
                        radius: namedRange, facing: namedCenter.orientation, namedCreature: true, triggered: c.triggered);
                    remoteDamage ~= RemoteAreaDamage(creature.node, hit);
                }
            }
            if (!scripted.length && entries.length && namedShape == ImplicitTarget.unitScriptNearCaster
                && !databaseSpellEffect(spell.effect[namedEffect]))
                targets = [me.state.guid];
        }
    }

    /// Each of effect `i`'s `targets` (`go`): its hit rolled once (a creature's reflect too); a hostile area's on
    /// another node sent there.
    private void rollHits(ref GoState s, size_t i, const(ulong)[] targets, bool remoteArea)
    {
        with (s)
        {
            foreach (target; targets)
            {
                if (!questVisible(target))
                    continue;
                if (remoteArea)
                    if (const node = me.map.nodeOf(target))
                    {
                        const center = me.state.position;
                        auto hit = AreaDamage(caster: me.state.guid, target: target, spell: spell.id,
                            effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId, x: center.x, y: center.y,
                            z: center.z, radius: spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData)));
                        remoteDamage ~= RemoteAreaDamage(node, hit);
                        continue;
                    }
                effectTargets[i] ~= target;
                if (target !in missOf)
                {
                    missOf[target] = c.custom.alwaysHits ? SpellMissInfo.none : playerReflect(spell, target, rollHit(*spell, target));
                    // A creature's reflect sends it back at the player (Ward of the Eye, Spell Reflection: CMaNGOS's
                    // `GetReflectChance`), as the creature's own cast once this one is done.
                    if (missOf[target] == SpellMissInfo.none && target != me.state.guid)
                        if (auto creature = me.map.creatureAt(target))
                        {
                            import dmangos.world.spells.casting : isReflectable, reflectChance;
                            import std.random : uniform01;

                            const chance = isReflectable(*spell) && spellEnemy(creature)
                                ? reflectChance(creature.auras, spell.casting.school) : 0;
                            if (chance > 0 && uniform01(me.map.random) * 100 < chance)
                            {
                                missOf[target] = SpellMissInfo.reflect;
                                reflectedByCreatures ~= creature;
                            }
                        }
                    if (missOf[target] == SpellMissInfo.immune) // (a player's ward used up: Fear Ward)
                        if (auto other = me.map.unit(target))
                            if (other.kind == UnitKind.player)
                                other.session.classRules.spellResistedBy(spell, me.unit);
                    results ~= TargetResult(target, missOf[target]);
                }
            }
        }
    }

    /// `go` past its hits: the ammunition taken, an outdoor object's placement saved (then paid for); an error if
    /// that failed.
    private SpellCastResult commitCast(ref GoState s)
    {
        with (s)
        {
            // The ammunition (or the thrown weapon) goes once the hits are rolled, as CMaNGOS's `Spell::cast` takes
            // it after `FillTargetMap`: the last throwing knife is thrown with the skill of the hand that held it.
            // An auto-repeating shot's is taken as it shoots.
            if (!c.triggered && c.castItemEntry == 0 && !AutoRepeat.repeats(spell))
            {
                takeAmmo(spell);
                me.flushInventory();
            }
            if (wildObjectOnly)
            {
                import dmangos.world.spells.caster : Caster;
                import dmangos.world.spells.spawning : OutdoorObjectCast, commitWildObjectCast;
                import std.algorithm.searching : any;

                if (effectTargets[0].any!(target => missOf[target] == SpellMissInfo.none))
                {
                    auto caster = Caster.of(character);
                    final switch (commitWildObjectCast(caster, spell, c.targets))
                    {
                    case OutdoorObjectCast.ordinary: break;
                    case OutdoorObjectCast.committed:
                        c.tryMarkEffectDone(0);
                        break;
                    case OutdoorObjectCast.failed:
                        if (!c.triggered)
                        {
                            const number = castRequestNumber(c);
                            foreach (packet; spellFailurePackets(me.state.guid, spell.id, SpellCastResult.error, number))
                                me.map.sendToWatchers(character, packet, Yes.includeSelf);
                            deliverCastResult(spell.id, SpellCastResult.error, spell, number);
                        }
                        return SpellCastResult.error;
                    }
                }
                if (!c.triggered)
                    payForCast(s);
            }
        }
        return SpellCastResult.ok;
    }

    /// `go` shown: the result, the cast to everyone around with its targets, what a hostile spell ends, the misses.
    private void showCast(ref GoState s)
    {
        import dmangos.world.spells.damage : namedCreatureShape;

        with (s)
        {
            enum uint notAnAction = 0x10000000; // SPELL_ATTR_EX2_NOT_AN_ACTION
            static if (isWotlk) // achievements: the spell cast, the item it was cast from (TrinityCore's `Spell::_cast`)
                me.state.countCast(spell.id, c.triggered ? 0 : c.castItemEntry);
            static if (isWotlk) // a Death Knight's runes, once the hit is known (`dmangos.world.character.runes`)
                if (!c.triggered && !wildObjectOnly && c.castItemEntry == 0 && spell.casting.runeCostId)
                    runesShown = payRuneCost(character, env.clientData, spell.casting.runeCostId, results, c.targets.unit);
            if (!c.triggered)
            {
                if (!(spell.attributesEx2 & notAnAction))
                    auras.interruptOnCast(AuraInterrupt.actionLate, spell); // what a cast ends as it completes
                if (cooldownStarted)
                    cooldowns.checkpoint();
            }
            if (!c.triggered)
                deliverCastResult(spell.id, SpellCastResult.ok);
            auto displayedResults = results;
            if (remoteChannel)
                displayedResults ~= TargetResult(remoteChannel.combatGuid, SpellMissInfo.none);
            foreach (ref remote; remoteDamage)
                if (remote.hit.namedCreature)
                    displayedResults ~= TargetResult(remote.hit.target, SpellMissInfo.none);
            if (spellChain.length && (remoteHeals.length || remoteDamage.length))
            {
                displayedResults = null;
                foreach (ref bounce; spellChain)
                    displayedResults ~= TargetResult(bounce.target, missOf.get(bounce.target, SpellMissInfo.none));
            }
            else
                foreach (ref remote; remoteHeals)
                    if (remote.heal.target !in missOf)
                    {
                        missOf[remote.heal.target] = SpellMissInfo.none;
                        displayedResults ~= TargetResult(remote.heal.target, SpellMissInfo.none);
                    }
            auto displayTargets = c.targets;
            if (namedDestination)
            {
                displayTargets.mask |= TargetFlags.destLocation;
                displayTargets.dest = [namedCenter.x, namedCenter.y, namedCenter.z];
            }
            else if (hasObjectDestination)
            {
                displayTargets.mask |= TargetFlags.destLocation;
                displayTargets.dest = [objectDestination.x, objectDestination.y, objectDestination.z];
            }
            import dmangos.world.spells : serverOnlyOverride;

            if (!(spell.casting.attributesServerside & serverOnlyOverride))
                me.map.sendToWatchers(character, spellGoPacket(me.state.guid, spell.id, displayedResults, displayTargets,
                    c.castItemGuid, castRequestNumber(c), ammoShown(character, env.worldData, spell), runesShown,
                    skipGlobalCooldown: c.triggered), Yes.includeSelf);
            classRules.spellCastScript(spell, c.targets.unit ? c.targets.unit : me.state.guid); // `OnCast`
            // A hostile spell landed on another player (a duel, world PvP): what that ends (`HOSTILE_ACTION`).
            foreach (r; results)
                if (r.miss == SpellMissInfo.none && r.guid != me.state.guid)
                    if (auto other = melee.playerOnMap(r.guid))
                        if (canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                            groups.sameGroup(me.state.guid, other.state.guid)))
                            other.auras.interrupt(AuraInterrupt.hostileAction);
            foreach (r; results)
                if (r.miss != SpellMissInfo.none)
                {
                    me.map.sendToWatchers(character, spellMissLog(spell.id, me.state.guid, r.guid, r.miss),
                        Yes.includeSelf);
                    if (auto creature = cast(Creature) me.map.findObject(r.guid))
                        spellAttacked(creature, 0);
                    // A player too: "failed hostile spell hits count as attack made against target" (CMaNGOS's
                    // `CasterHitTargetWithSpell`, `success` false): both fight, the flags as for a hit, nobody stood
                    // up (audit 2026-12-01).
                    else if (auto other = melee.playerOnMap(r.guid))
                        if (canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                            groups.sameGroup(me.state.guid, other.state.guid)))
                        {
                            other.pvp.pvpHitBy(character, pvp.isPvP);
                            other.melee.enterCombatFor(other.melee.combatLinger);
                            melee.enterCombatFor(melee.combatLinger);
                        }
                }
        }
    }

    /// `go`'s effects on each target hit: now, or as its missile lands; the creatures' reflects.
    private void applyEffects(ref GoState s)
    {
        import std.algorithm : count, filter;
        import std.array : array;
        import dmangos.world.spells.damage : namedCreatureShape;

        with (s)
        {
            chargedAtStart ~= me.state.auras.list.filter!(a => a.charges != 0).array; // (`spendChargedMods`)
            foreach (i; 0 .. 3)
            {
                c.areaTargets[i] = cast(uint)(effectTargets[i].length + remoteDamage.count!(r => r.hit.effect == i));
                if (spell.effect[i] == SpellEffect.applyAreaAuraParty || spell.effect[i] == SpellEffect.applyAreaAuraPet
                        || spell.effect[i] == SpellEffect.applyAreaAuraRaid
                        || spell.effect[i] == SpellEffect.applyAreaAuraOwner) // on the caster, whoever else it reaches
                    c.auraEffects[me.state.guid] |= cast(ubyte)(1 << i);
                else if (spell.effect[i] == SpellEffect.applyAura)
                    foreach (target; effectTargets[i])
                        c.auraEffects[target] |= cast(ubyte)(1 << i);
            }
            // A missile (`speed`) reaches each target after its flight: the effects then.
            pendingBefore = pendingHits.length;
            foreach (i; 0 .. 3)
                foreach (target; effectTargets[i])
                    if (missOf[target] == SpellMissInfo.none)
                    {
                        const flight = namedDestination && namedCreatureShape(*spell, i) == namedShape
                            ? missileFlightMs(*spell, me.state.position, namedCenter)
                            : throwsAtSpot(*spell, i, c.targets) ? flightTime(*spell, c.targets.dest)
                            : flightTime(spell, target);
                        if (flight > 0)
                            pendingHits ~= PendingHit(spell, i, target, c, flight, bounceOf.get(target, 0));
                        else
                            doEffect(spell, i, target, c, bounceOf.get(target, 0));
                    }
            foreach (ref remote; remoteHeals)
                sendRolledPartyHeal(spell, c, remote);
            foreach (ref remote; remoteDamage)
                sendRolledReplicaEffect(spell, c, remote);
            foreach (creature; reflectedByCreatures)
                if (creature.alive && creature.ai !is null)
                    creature.ai.reflectBack(spell, me.state.guid);
            resultsRolled(spell, results);
        }
    }

    /// `go`'s channel goes on (`SPELL_ATTR_EX_IS_CHANNELED`, `_IS_SELF_CHANNELED`), at a named creature or a drain
    /// on another node too.
    private void goOnChanneling(ref GoState s)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        with (s)
        {
            // A channelled spell goes on (`SPELL_ATTR_EX_IS_CHANNELED`, `_IS_SELF_CHANNELED`).
            enum uint channeled = 0x04, selfChanneled = 0x40;
            if ((spell.attributesEx & (channeled | selfChanneled)) && !c.triggered && !channel.failed)
            {
                channel.start(spell, recipient ? recipient.combatGuid : c.targets.unit ? c.targets.unit
                    : results.length ? results[0].guid : 0); // (what it is
                    // aimed at: Arcane Missiles' aura is on its caster)
                if (paid > 0 && spell.casting.powerType == Power.mana && channel.spell is spell)
                    me.state.manaSpent(channel.timer); // the five-second rule: as long as the channel, if longer
                if (recipient.node && channel.spell is spell)
                {
                    const at = me.state.position;
                    channel.namedPeer = recipient.node;
                    const first = remoteSpells.namedCreatureEffectFor(spell, namedChannel, recipientEntry);
                    auto hit = AreaDamage(channelToken: channel.namedSequence, caster: me.state.guid,
                        target: recipient.combatGuid, spell: spell.id,
                        effect: cast(ubyte) first, map: me.map.id, instance: me.map.instanceId,
                        x: at.x, y: at.y, z: at.z, radius: namedCreatureRange(*spell, env.clientData),
                        namedCreature: true, channelled: true);
                    auto remote = RemoteAreaDamage(recipient.node, hit);
                    if (!sendRolledReplicaEffect(spell, c, remote))
                        channel.end(Yes.cancelled);
                }
                else if (recipient.creature !is null && channel.spell is spell)
                {
                    if (auto aura = recipient.creature.auras.find(spell.id, me.state.guid))
                    {
                        aura.channelToken = channel.namedSequence;
                        channel.namedConfirmed = true;
                    }
                    else
                        channel.end(Yes.cancelled);
                }
                else if (drain && channel.spell is spell)
                    castProcAtReplica(spell, drain.combatGuid, drain.node, c.custom, channelled: true);
            }
            channel.failed = false;
        }
    }

    /// `go`'s end: the creatures' scripts, quests, the cast-end procs, the charges spent, a missed ability's power
    /// back, an auto attack stopped, combo points used, the class rules after it.
    private void finishCast(ref GoState s)
    {
        enum uint channeled = 0x04, selfChanneled = 0x40;
        with (s)
        {
            // `SpellHit` for the creatures hit (their scripts).
            foreach (r; results)
                if (r.miss == SpellMissInfo.none)
                    if (auto creature = cast(Creature) me.map.findObject(r.guid))
                        if ((creature.alive || reachesTheDead(*spell)) && creature.ai !is null)
                            creature.ai.spellHitBy(me.state.guid, spell.id, 1u << spell.casting.school);
            // Quest objectives for a spell cast at a creature or game object (`ReqSpellCast`), a channel's when it ends.
            if (!(spell.attributesEx & (channeled | selfChanneled)) && !AutoRepeat.repeats(spell) && !isNextMeleeSwingSpell(*spell))
                foreach (r; results)
                    if (r.miss == SpellMissInfo.none)
                        quests.rewardPlayerAndGroupAtCast(r.guid, spell.id);
            // The cast is over: the procs that wait for that (`PROC_EX_CAST_END`: Elemental Focus), on a harmful spell at an
            // enemy as such, else as a helpful one.
            if (!c.triggered && results.length)
            {
                import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

                bool harmful;
                UnitRef first;
                foreach (r; results)
                    if (r.guid != me.state.guid)
                        if (auto u = me.map.unit(r.guid))
                        {
                            harmful |= canAttack(melee.relatingNow(), u.relating, env.clientData,
                                groups.sameGroup(me.state.guid, r.guid));
                            if (!first)
                                first = u;
                        }
                auras.procAuras(spellProcFlags(*spell, harmful ? No.positive : Yes.positive, No.victim), first, ProcHit(spell, ProcEx.castEnd, 0, 0, harmful));
            }
            // A missile's that change what it does where it lands (Elemental Mastery's crit) are spent as it lands; the
            // others (Presence of Mind's cast time) now.
            import std.algorithm.iteration : filter;
            import std.algorithm.searching : any;
            import std.array : array;

            if (pendingHits.any!(h => h.spell is spell))
            {
                missileSpends ~= MissileSpend(spell, chargedAtStart.filter!(a => changesImpact(a)).array, c.triggered);
                spendChargedMods(spell, chargedAtStart.filter!(a => !changesImpact(a)).array, c.triggered);
            }
            else
                spendChargedMods(spell, chargedAtStart, c.triggered);
            castSpent(spell, results, paid, c.triggered);
            // What stops the caster's own attack (Gouge, Sap, Blind, Polymorph, Scatter Shot): its swings, its shots.
            enum uint cancelsAutoAttack = 0x00100000; // SPELL_ATTR_CANCELS_AUTO_ATTACK_COMBAT
            if (spell.attributes & cancelsAutoAttack)
            {
                if (spell.casting.dmgClass == DamageClass.ranged)
                    autoRepeat.stop();
                melee.stop(No.clientInitiated);
            }
            if (combo.spending)
            {
                bool missedEnemy;
                foreach (r; results)
                    missedEnemy |= r.miss != SpellMissInfo.none && r.guid != me.state.guid;
                if (!missedEnemy)
                    combo.clear();
            }
            // Its scripts hear where it landed (`OnHit`), and the class rules do what follows it.
            ulong[] landed, dodgedBy;
            foreach (r; results)
            {
                classRules.spellLandedScript(spell, r.guid, r.miss != SpellMissInfo.none);
                if (r.miss == SpellMissInfo.none)
                    landed ~= r.guid;
                else if (r.miss == SpellMissInfo.dodge && spell.casting.dmgClass == DamageClass.melee)
                    dodgedBy ~= r.guid;
            }
            spellThreatBonus(spell, landed, results.length);
            landedWithoutDamageProcs(spell, c.triggered, landed);
            physicalClasses.effectsLanded(spell, landed, c.targets.unit); // Entrapment; the spells linked to it
            classRules.afterEffects(spell, landed, dodgedBy);
            harmlessHitProcs(spell, landed);
            me.flushPlayerChanges();
            if (pendingHits.length > pendingBefore)
                pets.checkpointSummons(Yes.immediate);
        }
    }

    /// The hit roll at `target` (`dmangos.world.spells.effects.rollHit`).
    SpellMissInfo rollHit(const ref SpellInfo spell, ulong target)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.effects;

        auto caster = Caster.of(character);
        return dmangos.world.spells.effects.rollHit(caster, &spell, target == me.state.guid ? UnitRef.init : me.map.unit(target));
    }

    // -----------------------------------------------------------------------
    // Effects
    // -----------------------------------------------------------------------

    private static struct RemotePartyHeal
    {
        ushort peer;
        PartyHeal heal;
        uint bounce;
    }

    private static struct RemoteAreaDamage
    {
        ushort peer;
        AreaDamage hit;
        uint bounce;
    }

    private void rollAreaDamage(const(SpellInfo)* spell, const ref Casting c, ref RemoteAreaDamage remote)
    {
        import dmangos.world.combat : creatureTypes;
        import dmangos.world.spells.damage : SpellBounce;

        const school = spell.casting.school;
        auto hit = &remote.hit;
        const value = classRules.schoolDamage(spell, hit.effect, hit.target, effectAmount(spell, hit.effect));
        const base = max(0, value) + spellDamageBonus(spell, school);
        const damage = SpellBounce(spell.casting.dmgMultiplier[hit.effect], remote.bounce)
            .scale(spellMod(SpellModOp.damage, spell, base));
        uint creatureType = creatureTypeHumanoid;
        const target = me.map.observedUnit(hit.target);
        if (const proto = target.isCreature ? target.entry in env.worldData.creatureTemplates : null)
            creatureType = proto.creatureType;
        const versus = creatureType < creatureTypes ? me.state.damageMods.versus[creatureType] : 1;
        hit.amount = damage * me.state.damageMods.school[school] * versus;
        hit.threatFactor = me.state.damageMods.threat[school] * threatFactor(spell);
        hit.frozenCritBonus = classRules.frozenTargetCritBonus(spell); // (Fingers of Frost: as if frozen)
        hit.critChance = spellCritOf(spell) + (isWotlk && classRules.fingersOfFrost(spell) ? hit.frozenCritBonus : 0);
        hit.resistanceModifier = me.state.auras.totalByMiscMask(AuraType.modTargetResistance, 1 << school);
        hit.suppressProcs = c.custom.by !is null;
        hit.critBonusFlat = spellMod(SpellModOp.critDamageBonus, spell, 0.0f);
        hit.critBonusFactor = spellMod(SpellModOp.critDamageBonus, spell, 1.0f) - hit.critBonusFlat;
    }

    private bool sendRolledReplicaEffect(const(SpellInfo)* spell, const ref Casting c, ref RemoteAreaDamage remote)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.auraapplication : auraCast;
        import dmangos.world.spells.damage : crystalPrison, remoteTargetAuraEffects, rollHealing;

        auto hit = &remote.hit;
        const i = hit.effect;
        const outer = classRules.effectCustom;
        classRules.effectCustom = c.custom;
        scope (exit)
            classRules.effectCustom = outer;
        auto caster = Caster.of(character);
        hit.casterLevel = me.state.level;
        hit.hitBonus = spellHitBonusOf(spell);
        hit.alwaysHits = hit.playerProjectile || c.custom.alwaysHits;
        const damage = spell.effect[i] == SpellEffect.schoolDamage;
        if (damage)
            rollAreaDamage(spell, c, remote);
        if (hit.channelled && spell.id == crystalPrison)
        {
            const school = spell.casting.school;
            hit.amount = cast(int) (effectAmount(spell, 0) * (school < 7 ? me.state.damageMods.threat[school] : 1));
        }
        const mask = spell.effect[i] == SpellEffect.applyAura || (damage && hit.namedCreature)
            ? remoteTargetAuraEffects(*spell, i) : 0;
        if (mask)
        {
            const aura = auraCast(caster, spell, mask);
            hit.auraMs = aura.ms;
            hit.auraValues = aura.values;
            const school = spell.casting.school;
            foreach (j, type; spell.casting.applyAuraName)
                if ((mask & (1 << j)) && (type == AuraType.periodicDamage || type == AuraType.periodicLeech)
                    && school < 7)
                {
                    hit.threatFactor = me.state.damageMods.threat[school] * threatFactor(spell);
                    hit.resistanceModifier = me.state.auras.totalByMiscMask(AuraType.modTargetResistance, 1 << school);
                    break;
                }
        }
        else if (!damage && spell.effect[i] == SpellEffect.heal)
        {
            const amount = spellMod(SpellModOp.damage, spell, effectAmount(spell, i));
            hit.amount = amount > 0 ? rollHealing(caster, spell, amount, hit.critical) : 0;
        }
        return remoteSpells.sendReplicaSpell(me.map, remote.peer, spell, *hit);
    }

    /// A proc's effects on a named target are applied where that target is simulated.
    package void castProcAtReplica(const(SpellInfo)* spell, ulong target, ushort node,
        imported!"dmangos.world.spells.classspells".CustomValues custom, bool channelled = false)
    {
        import dmangos.world.spells.damage : isTargetedProcEffect;

        if (cluster.sendAreaDamage is null || node == env.node)
            return;
        const at = me.state.position;
        Casting local;
        local.spell = spell;
        local.custom = custom;
        local.triggered = true;
        local.targets = SpellTargets(TargetFlags.unit, me.state.guid);
        foreach (i, effect; spell.effect)
            if (effect == SpellEffect.applyAura && spell.implicitTargetA[i] == ImplicitTarget.caster
                && spell.casting.implicitTargetB[i] == ImplicitTarget.none)
                local.auraEffects[me.state.guid] |= cast(ubyte)(1 << i);
        foreach (i, effect; spell.effect)
        {
            if (effect && spell.implicitTargetA[i] == ImplicitTarget.caster
                && spell.casting.implicitTargetB[i] == ImplicitTarget.none)
            {
                doEffect(spell, i, me.state.guid, local);
                continue;
            }
            if (!isTargetedProcEffect(*spell, i))
                continue;
            const within = spellMod(SpellModOp.range, spell, range(*spell, env.clientData)[1]);
            auto hit = AreaDamage(caster: me.state.guid, target: target, spell: spell.id, effect: cast(ubyte) i,
                map: me.map.id, instance: me.map.instanceId, x: at.x, y: at.y, z: at.z,
                radius: within > 0 ? within : env.settings.visibilityDistance, triggered: !channelled,
                channelled: channelled);
            auto remote = RemoteAreaDamage(node, hit);
            sendRolledReplicaEffect(spell, local, remote);
        }
    }

    package(dmangos.world.spells) void updateReplicaChannel(const(SpellInfo)* spell, UnitRef target, int remaining, ulong namedToken)
    {
        auto hit = AreaDamage(caster: me.state.guid, target: target.combatGuid, spell: spell.id, map: me.map.id,
            instance: me.map.instanceId, namedCreature: namedToken != 0, channelled: true,
            channelUpdate: true, auraMs: remaining, channelToken: namedToken);
        remoteSpells.sendReplicaSpell(me.map, target.node, spell, hit);
    }

    private void collectPartyHeals(const(SpellInfo)* spell, size_t i, ref RemotePartyHeal[] found)
    {
        import dmangos.world.spells.damage : isPartyHealEffect, withinPartyHealRadius;

        if (!isPartyHealEffect(*spell, i))
            return;
        const group = groups.of(me.state.guid);
        if (group is null)
            return;
        const center = me.state.position;
        PartyHeal heal = {caster: me.state.guid, spell: spell.id, effect: cast(ubyte) i,
            map: me.map.id, instance: me.map.instanceId, group: group.id, x: center.x, y: center.y, z: center.z,
            radius: spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData))};
        const subGroup = group.subGroupOf(me.state.guid);
        foreach (ref member; group.members)
            if (member.subGroup == subGroup && players.onlinePlayer(member.guid) is null)
                if (auto other = me.map.observedUnit(member.guid))
                    if (other.isPlayer && other.node != env.node && other.health && withinPartyHealRadius(heal, other.position))
                    {
                        heal.target = member.guid;
                        found ~= RemotePartyHeal(other.node, heal);
                    }
    }

    private void sendRolledPartyHeal(const(SpellInfo)* spell, const ref Casting c, ref RemotePartyHeal remote)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : rollHealing, SpellBounce;

        const outer = classRules.effectCustom;
        classRules.effectCustom = c.custom;
        scope (exit)
            classRules.effectCustom = outer;
        const value = spellMod(SpellModOp.damage, spell, effectAmount(spell, remote.heal.effect));
        if (value > 0)
        {
            auto healer = Caster.of(character);
            remote.heal.amount = rollHealing(healer, spell, value, remote.heal.critical,
                SpellBounce(spell.casting.dmgMultiplier[remote.heal.effect], remote.bounce));
            remote.heal.threatFlat = spellMod(SpellModOp.threat, spell, 0.0f);
            remote.heal.threatFactor = threatFactor(spell) - remote.heal.threatFlat;
            remote.heal.suppressProcs = c.custom.by !is null;
            remote.heal.sequence = ids.nextGameplaySequence();
            cluster.sendPartyHeal(remote.peer, remote.heal);
        }
    }
}
