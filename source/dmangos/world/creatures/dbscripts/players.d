/**
 * The commands for the player a script runs with: quest credit, teleports, items, mail, experience, and
 * stopping on a condition; and that player when another node simulates it.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.players;

mixin template DbScriptPlayers()
{
    /**
     * The player a step began with that this node does not simulate (its guid 0 if none), and where its copy
     * here is, if one is (`mirror`). After a crash the player's region and the script's can go to two different
     * survivors: the script runs on here, its player there.
     */
    private ScriptThing remoteScriptPlayer(ScriptThing source, ScriptThing target)
    {
        import dmangos.world.objects : highGuidOf, HighGuid;

        foreach (guid; stepObjects)
        {
            if (!guid || highGuidOf(guid) != HighGuid.player || context.onlinePlayer(guid) !is null)
                continue;
            foreach (o; [target, source])
                if (o.guid == guid && o.mirror !is null)
                    return o;
            return ScriptThing(guid);
        }
        return ScriptThing.init;
    }

    /**
     * A quest-credit step whose player another node simulates: the credit goes to that node
     * (`ScriptQuestCredit`), after the step's claim when it has one.
     */
    private void creditRemoteScriptPlayer(Map map, ulong player, ScriptQuestCredit.Kind kind, uint id,
        ulong rewarder, OutdoorScriptStep* planned)
    {
        if (context.cluster.scriptQuestCreditElsewhere is null)
            return;
        const credit = ScriptQuestCredit(player, kind, id, rewarder, context.config.cluster.nodeId, context.nextGameplaySequence());
        if (planned !is null)
            planned.credits ~= credit;
        else if (!context.database.enqueueScriptQuestCredit(context.config.realmId, credit))
            return;
        // The owner's poll also finds the row if the player moves or either worker loses its link.
        const node = context.remoteKillRecipient(player, map).node;
        if (!node || node == context.config.cluster.nodeId)
            return;
        auto notifyOwner = () { context.cluster.scriptQuestCreditElsewhere(node, credit); };
        if (planned !is null)
            planned.afterCommit ~= notifyOwner;
        else
            notifyOwner();
    }

    /// `executeScriptCommand`'s `teleportTo`, `createItem` and `sendTaxiPath`, the player's (source's or target's):
    /// carried out once the step is committed (CMaNGOS's `SCRIPT_COMMAND_*` 6, 17, 30).
    private void playerCommand(ScriptCall call)
    {
        import dmangos.world.objects.movement : Position;

        auto who = call.player;
        if (who is null || who.state is null)
            return;
        const step = *call.step;
        switch (step.command)
        {
        case ScriptCommand.teleportTo:
            const to = Position(step.x, step.y, step.z, step.o);
            return afterCommitOrNow(call.planned, () { who.travel.teleportTo(step.datalong2, to); });
        case ScriptCommand.sendMail: // (`dataint[0]`'s delay: at once)
        {
            const sender = step.datalong2 ? step.datalong2
                : call.source.creature !is null ? call.source.creature.template_.entry : 0;
            const receiver = who.state.lowGuid;
            if (step.datalong)
                afterCommitOrNow(call.planned, () { context.templateLetter(step.datalong, sender, receiver, step.datalong3); });
            return;
        }
        case ScriptCommand.createItem:
            if (step.datalong)
                afterCommitOrNow(call.planned,
                    () { who.gmActions.giveItem(step.datalong, step.datalong2 ? step.datalong2 : 1, Yes.received); });
            return;
        case ScriptCommand.stopExperience:
            return afterCommitOrNow(call.planned, () { who.state.stopExperience(step.datalong != 0); });
        default: // sendTaxiPath
            if (step.datalong)
                afterCommitOrNow(call.planned, () { who.taxi.flyTaxiPath(step.datalong); });
            return;
        }
    }

    /// `executeScriptCommand`'s `terminateCondition`: whether the script stops (its quest failed for the player; not
    /// yet for its group).
    private bool terminatesOnCondition(ScriptCall call)
    {
        const met = scriptConditionMet(call.map, call.step.datalong, call.player);
        if ((call.step.dataFlags & ScriptFlag.commandAdditional) ? met : !met)
            return false;
        if (call.step.datalong2 && call.player !is null)
            call.player.questFailedBy(call.step.datalong2);
        return true;
    }

    /// `executeScriptCommand`'s `questExplored`.
    private void questExploredCommand(ScriptCall call)
    {
        with (call)
        {
            const place = source.creatureOrGo ? source : (target.creatureOrGo ? target : ScriptThing.init);
            if (step.datalong2 && !place.exists)
                return;
            if (player is null)
            {
                // Another node may simulate the player: from its copy here, the distance can be checked.
                const elsewhere = remoteScriptPlayer(source, target);
                if (!elsewhere.guid || (step.datalong2 && elsewhere.mirror is null))
                    return;
                bool far = place.creature !is null && !place.creature.alive;
                if (!far && step.datalong2)
                    far = distanceSq(place.position, elsewhere.position) > float(step.datalong2) ^^ 2;
                creditRemoteScriptPlayer(map, elsewhere.guid,
                    far ? ScriptQuestCredit.Kind.failed : ScriptQuestCredit.Kind.explored, step.datalong, 0, planned);
                return;
            }
            bool fail = place.creature !is null && !place.creature.alive;
            if (!fail && step.datalong2)
                fail = distanceSq(place.position, player.state.position) > float(step.datalong2) ^^ 2;
            alias Kind = ScriptQuestEffect.Kind;
            auto effect = ScriptQuestEffect(player, fail ? Kind.failed : Kind.explored, step.datalong);
            if (planned !is null)
                planned.add(effect);
            else
                effect.apply();
            return;
        }
    }

    /// `executeScriptCommand`'s `killCredit`.
    private void killCreditCommand(ScriptCall call)
    {
        with (call)
        {
            auto rewarder = source.creature !is null ? source.creature : target.creature;
            const entry = step.datalong ? step.datalong : (rewarder !is null ? rewarder.template_.entry : 0);
            if (entry == 0)
                return;
            if (player is null)
            {
                const elsewhere = remoteScriptPlayer(source, target);
                if (elsewhere.guid)
                    creditRemoteScriptPlayer(map, elsewhere.guid, ScriptQuestCredit.Kind.kill, entry,
                        rewarder !is null ? rewarder.guid : 0, planned);
                return;
            }
            auto effect = ScriptQuestEffect(player, ScriptQuestEffect.Kind.kill, entry, rewarder !is null ? rewarder.guid : 0);
            if (planned !is null)
                planned.add(effect);
            else
                effect.apply();
            return;
        }
    }
}
