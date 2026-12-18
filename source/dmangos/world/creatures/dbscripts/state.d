/**
 * The commands that change a unit's or object's state: flags, fields, looks, faction, models, npc flags,
 * running, attacking, sounds, object states and world states.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.state;

mixin template DbScriptState()
{
    /// `executeScriptCommand`'s `setRun`, `attackStart` and `playSound` (CMaNGOS's `SCRIPT_COMMAND_*` 25, 26, 16).
    private void unitCommand(ScriptCall call)
    {
        with (call)
            switch (step.command)
            {
            case ScriptCommand.setRun:
                if (creature !is null && creature.ai !is null)
                    creature.ai.scriptWalk(step.datalong ? 1 : 0);
                return;
            case ScriptCommand.setActiveObject: // (a game object's: not yet)
                if (creature !is null)
                    creature.keepSpawnLoaded = step.datalong != 0;
                return;
            case ScriptCommand.attackStart:
                if (creature !is null && creature.ai !is null && target.exists && target.guid != creature.guid)
                    creature.ai.scriptAttack(target.guid);
                return;
            default: // playSound: to the player alone, or to all near the source
            {
                enum uint toTargetPlayer = 1;
                enum float hearing = 100;
                const sound = imported!"dmangos.protocol.worldstate".playSound(step.datalong);
                if (step.datalong2 & toTargetPlayer)
                {
                    if (player !is null)
                        afterCommitOrNow(planned, () => player.deliver(sound));
                }
                else if (source.exists)
                {
                    const at = source.position;
                    afterCommitOrNow(planned, () => map.sendInRange(at, hearing, sound));
                }
                return;
            }
            }
    }

    /// `executeScriptCommand`'s `fieldSet`, `setEquipmentSlots`, `modifyUnitFlags` and `setSheathe`, the source
    /// creature's (CMaNGOS's `SCRIPT_COMMAND_*` 2, 42, 48, 54).
    private void creatureLookCommand(ScriptCall call)
    {
        import dmangos.world.creatures.creature : virtualItemOf;
        import dmangos.world.objects.updatefields;

        auto creature = call.creature;
        if (creature is null || creature.ai is null)
            return;
        const step = call.step;
        switch (step.command)
        {
        case ScriptCommand.fieldSet:
            if (step.datalong <= 3 || step.datalong >= UNIT_END)
                return;
            creature.values.setSlot(step.datalong, step.datalong2);
            break;
        case ScriptCommand.setEquipmentSlots:
            if (step.datalong)
                foreach (slot; 0 .. 3)
                    creature.setVirtualItem(slot, creature.templateEquipment[slot]);
            foreach (slot; 0 .. 3)
                if (step.dataint[slot] >= 0)
                    creature.setVirtualItem(slot, virtualItemOf(cast(uint) step.dataint[slot], context.worldData.items, context.clientData));
            break;
        case ScriptCommand.modifyUnitFlags:
        {
            enum uint remove = 0, add = 1;
            const set = step.datalong2 == add ? true : step.datalong2 == remove ? false
                : (creature.values.unitFlags & step.datalong) != step.datalong;
            creature.ai.scriptUnitFlags(creature.guid, step.datalong, set);
            return;
        }
        case ScriptCommand.setGossipMenu:
            creature.scriptGossipMenu = step.datalong;
            return;
        case ScriptCommand.updateTemplate: // (`datalong2`'s team picks a faction where a template has two: ours one)
            creature.ai.scriptUpdateTemplate(step.datalong);
            return;
        case ScriptCommand.setHover: // (as its spawn's hover flag; the flying animation's byte flag is not set)
            creature.spawnHover = step.datalong != 0;
            creature.refreshAuraMovement(call.map);
            return;
        default: // setSheathe
            creature.ai.scriptSheath(step.datalong);
            return;
        }
        call.map.flushCreature(creature);
    }

    /// `executeScriptCommand`'s `flagSet` and `flagRemove`.
    private void flagSetCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            if (creature is null || step.datalong <= 3 || step.datalong >= UNIT_END)
                return;
            const now = creature.values[step.datalong];
            creature.values.setSlot(step.datalong, step.command == ScriptCommand.flagSet ? now | step.datalong2
                : now & ~step.datalong2);
            map.flushCreature(creature);
            return;
        }
    }

    /**
     * `executeScriptCommand`'s `activateObject`, `resetGameObject`, `goLockState` (`GAMEOBJECT_FLAGS` 0x2 locked, 0x10 not interactable), `respawn` (as a
     * pack's dead member comes back: `respawnLinked`) and `interruptSpell` (the command list: CMaNGOS-tbc
     * doc/script_commands.txt, whose database this is).
     */
    private void stateCommand(ScriptCall call)
    {
        with (call)
        {
            import dmangos.world.objects.updatefields : GAMEOBJECT_FLAGS;

            enum uint goFlagLocked = 0x2, goFlagNoInteract = 0x10;
            switch (step.command)
            {
            case ScriptCommand.activateObject:
            {
                import dmangos.world.objects.gameobject : GameObjectType;

                auto go = target.go !is null ? target.go : source.go;
                if (go is null)
                    return;
                if (step.dataFlags & ScriptFlag.commandAdditional)
                    return map.sendToObservers(go.guid,
                        imported!"dmangos.protocol.gameobject".gameObjectAnimation(go.guid, step.datalong));
                if (go.type == GameObjectType.door || go.type == GameObjectType.button)
                    return scriptOpenable(map, go.guid, 0, open: true, planned);
                if (go.type == GameObjectType.trap)
                    return map.triggerTimedTrap(go);
                trace!"database script %s: activating game object type %s not handled"(step.id, go.type);
                return;
            }
            case ScriptCommand.resetGameObject:
            {
                import dmangos.world.objects.gameobject : GameObjectType;

                auto go = target.go !is null ? target.go : source.go;
                if (go !is null && (go.type == GameObjectType.door || go.type == GameObjectType.button))
                    scriptOpenable(map, go.guid, 0, go.type == GameObjectType.door && go.template_.door.startOpen,
                        planned);
                return;
            }
            case ScriptCommand.goLockState:
            {
                auto go = source.go !is null ? source.go : target.go;
                if (go is null)
                    return;
                uint flags = go.values.get!GAMEOBJECT_FLAGS;
                if (step.datalong & 0x1)
                    flags |= goFlagLocked;
                else if (step.datalong & 0x2)
                    flags &= ~goFlagLocked;
                if (step.datalong & 0x4)
                    flags |= goFlagNoInteract;
                else if (step.datalong & 0x8)
                    flags &= ~goFlagNoInteract;
                go.values.set!GAMEOBJECT_FLAGS(flags);
                map.flushGameObject(go);
                return;
            }
            case ScriptCommand.respawn:
                import dmangos.world.creatures.creature : TempSpawnType;

                if (creature is null || creature.alive || creature.summon.type != TempSpawnType.none
                        || creature.petOwner)
                    return;
                if (creature.instanceId)
                    return context.respawnInCopy(map, &creature.spawn, creature);
                if (map.findObject(creature.guid) is creature)
                    map.corpseExpired(creature);
                context.respawnSpawnNow(creature.spawn.guid);
                return;
            default: // interruptSpell
                if (creature !is null && creature.ai !is null)
                    creature.ai.interruptCast();
                return;
            }
        }
    }

    /// `executeScriptCommand`'s `setFaction`.
    private void setFactionCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            if (planned !is null && source.mirror !is null)
            {
                const row = *step;
                planned.afterCommit ~= () { dispatchScriptCommand(type, row, map, source, target); };
                return;
            }
            if (creature is null)
                return;
            const faction = step.datalong ? step.datalong : creature.template_.faction;
            void apply()
            {
                creature.factionTemplate = context.clientData.factionTemplates.lookup(faction);
                creature.values.setFactionTemplate(faction);
                map.flushCreature(creature);
            }
            if (planned is null)
                apply();
            else
            {
                QuestActorCheckpoint saved;
                const current = creature.guid in context.recovery.outdoorQuestActors;
                if (creature.ai !is null && (current is null || !current.player)
                    && faction != creature.values.factionTemplate)
                    saved = context.recovery.outdoorCreatureCheckpoint(creature, &faction);
                if (saved.actor)
                    planned.changedActors ~= saved;
                planned.afterCommit ~= () {
                    if (saved.actor)
                    {
                        if (!context.recovery.ownsQuestActor(creature))
                            return;
                        context.recovery.outdoorQuestActors[saved.actor] = saved;
                    }
                    apply();
                };
            }
            return;
        }
    }

    /// `executeScriptCommand`'s `morphToEntryOrModel` and `mountToEntryOrModel`.
    private void morphToEntryOrModelCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            // A model (with the additional flag), or the model of a creature entry; 0 puts its own back (or dismounts).
            if (creature is null)
                return;
            import dmangos.world.creatures.creature : chooseDisplay;

            uint display = step.datalong;
            if (display && !(step.dataFlags & ScriptFlag.commandAdditional))
            {
                const t = step.datalong in context.worldData.creatureTemplates;
                display = t is null ? 0 : chooseDisplay(*t, context.spawnRandom);
                if (display == 0)
                    return;
            }
            if (step.command == ScriptCommand.mountToEntryOrModel)
                creature.values.set!UNIT_FIELD_MOUNTDISPLAYID(display);
            else
                creature.values.set!UNIT_FIELD_DISPLAYID(display ? display
                    : creature.values.get!UNIT_FIELD_NATIVEDISPLAYID);
            map.flushCreature(creature);
            return;
        }
    }

    /// `executeScriptCommand`'s `modifyNpcFlags`.
    private void modifyNpcFlagsCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            if (creature is null)
                return;
            const flags = creature.values.get!UNIT_NPC_FLAGS;
            uint changed = flags;
            if (step.datalong2 == 0)
                changed &= ~step.datalong;
            else if (step.datalong2 == 1)
                changed |= step.datalong;
            else if (step.datalong2 == 2)
                changed ^= step.datalong;
            creature.values.set!UNIT_NPC_FLAGS(changed);
            map.flushCreature(creature);
            return;
        }
    }

    /// `executeScriptCommand`'s `setWorldState`.
    private void setWorldStateCommand(ScriptCall call)
    {
        with (call)
        {
            if (step.dataint[0] <= 0)
                return;
            const state = OutdoorWorldState(map.id, cast(uint) step.dataint[0], step.dataint[1]);
            if (planned !is null)
                planned.worldStates ~= state;
            else if (map.instanceId || !context.config.cluster.enabled)
                map.scriptedWorldStates[state.id] = state.value;
            else if (context.canWrite())
            {
                context.database.saveOutdoorWorldState(context.config.realmId, state);
                context.conditions.outdoorWorldStates[map.id][state.id] = state.value;
            }
            return;
        }
    }
}
