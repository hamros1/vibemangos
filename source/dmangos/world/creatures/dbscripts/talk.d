/**
 * The talk and emote commands.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.talk;

mixin template DbScriptTalk()
{
    /// `executeScriptCommand`'s `talk`.
    private void talkCommand(ScriptCall call)
    {
        with (call)
        {
            auto speaker = creature is null || creature.ai is null ? context.onlinePlayer(source.guid) : null;
            if (speaker is null && (creature is null || creature.ai is null))
                return;
            int text = step.dataint[0];
            const group = step.datalong ? context.worldData.eventAi.textGroups.get(step.datalong, null) : null;
            if (step.datalong && group.length == 0)
                return;
            if (group.length)
                text = group[uniform(0, group.length)];
            else if (step.dataint[1]) // one of its filled lines at random
            {
                size_t filled = 2;
                for (; filled < 4 && step.dataint[filled]; ++filled) {}
                text = step.dataint[uniform(0, filled)];
            }
            if (text > 0 && speaker !is null) // a player's (its script reversed: Call the Headless Horseman's rhyme)
                speaker.scriptHooks.sayAsPlayer(text, target.guid);
            else if (text > 0)
                creature.ai.scriptText(text, target.guid);
        }
    }

    /// `executeScriptCommand`'s `emote`.
    private void emoteCommand(ScriptCall call)
    {
        with (call)
        {
            if (creature is null || creature.ai is null)
                return; // a player's emote: not yet
            uint[] emotes = [step.datalong];
            foreach (e; step.dataint)
            {
                if (!e)
                    break;
                emotes ~= cast(uint) e;
            }
            creature.ai.scriptEmote(emotes[uniform(0, emotes.length)]);
            return;
        }
    }
}
