/**
 * The commands that start more: spells cast, AI events sent, relay scripts.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.relays;

mixin template DbScriptRelays()
{
    /// `executeScriptCommand`'s `castSpell`.
    private void castSpellCommand(ScriptCall call)
    {
        with (call)
        {
            uint spell = step.datalong;
            size_t filled;
            while (filled < 4 && step.dataint[filled])
                ++filled;
            if (filled)
                if (const pick = uniform(0, filled + 1))
                    spell = step.dataint[pick - 1];
            const at = (step.dataFlags & ScriptFlag.commandAdditional) || !target.exists ? source : target;
            if (creature !is null && creature.ai !is null)
                creature.ai.scriptCast(spell, at.guid, 2 /* triggered */);
            else if (source.go !is null && target.exists)
            {
                // A game object casts through its target, at itself.
                if (auto session = cast(typeof(player)) context.onlinePlayer(target.guid))
                    session.spells.castTriggeredAt(spell, target.guid);
            }
            else if (auto session = cast(typeof(player)) context.onlinePlayer(source.guid))
                session.spells.castTriggeredAt(spell, at.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `sendAiEvent`.
    private void sendAiEventCommand(ScriptCall call)
    {
        with (call)
        {
            // An AI event of its type from the source: to the creatures around (within datalong2), or to the target.
            if (creature is null || creature.ai is null)
                return;
            if (step.datalong2)
                creature.ai.scriptThrowAiEvent(step.datalong, step.datalong2, target.guid);
            else if (target.creature !is null && target.creature.ai !is null)
                target.creature.ai.aiEventFrom(step.datalong, creature, target.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `startRelayScript`.
    private void startRelayScriptCommand(ScriptCall call)
    {
        with (call)
        {
            ulong remoteHome = noCell;
            if (planned !is null && source.mirror !is null)
            {
                remoteHome = forwardedRelayHome(map, source);
                if (remoteHome == noCell)
                {
                    const row = *step;
                    planned.afterCommit ~= () { dispatchScriptCommand(type, row, map, source, target); };
                    return;
                }
            }
            const relay = step.datalong2 ? context.worldData.dbScripts.randomRelay(step.datalong2) : step.datalong;
            if (!relay)
                return;
            if (planned is null)
                startScript(DbScriptType.relay, relay, map, source.guid, target.guid);
            else if (const steps = context.worldData.dbScripts.steps(DbScriptType.relay, relay))
            {
                auto run = prepareScriptRun(DbScriptType.relay, relay, map, source.guid, target.guid, steps);
                if (remoteHome != noCell)
                {
                    run.home = remoteHome;
                    run.anchor = source.guid;
                    planned.forwards ~= OutdoorSummonRequest(map: map.id, home: remoteHome,
                        kind: OutdoorSummonKind.relay);
                }
                else if (run.home == noCell)
                    run.home = planned.parentHome;
                trackOutdoorScript(run, force: true);
                run.outdoorSaved = true;
                planned.relayCheckpoints ~= outdoorScriptState(run, map, remoteHome == noCell);
                if (remoteHome == noCell)
                    planned.relays ~= run;
            }
            return;
        }
    }
}
