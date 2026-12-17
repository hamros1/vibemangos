/**
 * The scripts of spells (`spell_scripts`, or a script serving the spell by id), area triggers
 * (`scripted_areatrigger`), scripted events (`scripted_event_id`) and items (`item_template.ScriptName`): one each,
 * made on first use. The world context makes it and answers its `ScriptWorld` lookups from it
 * (docs/ARCHITECTURE.md, "Dependencies").
 */
module dmangos.world.data.scriptlookup;

import dmangos.scripting.registry : ScriptHandle, ScriptKind, ScriptRuntime;
import dmangos.world.core.worldenvironment : WorldEnvironment;

/// See the module documentation.
final class ScriptLookup
{
    private WorldEnvironment env;
    private ScriptRuntime scripts;

    /// Looks up in `env`'s world data, making the scripts in `scripts`.
    this(WorldEnvironment env, ScriptRuntime scripts)
    {
        this.env = env;
        this.scripts = scripts;
    }

    /// The script of spell `id` (`spell_scripts`); no handle if none serves it. One per spell.
    ScriptHandle spellScript(uint id)
    {
        // Where `spell_scripts` names none (or one that no module has), a script serving the spell by id.
        const name = id in env.worldData.spellScriptNames;
        if (name !is null && scripts.serves(ScriptKind.spell, *name))
            return statelessScript(ScriptKind.spell, id, env.worldData.spellScriptNames, spellScripts);
        return statelessScript(ScriptKind.spell, id, scripts.spellsServedById, spellScripts);
    }

    /// The script of area trigger `id` (`scripted_areatrigger`); no handle if none serves it. One per trigger.
    ScriptHandle areaTriggerScript(uint id)
    {
        return statelessScript(ScriptKind.areaTrigger, id, env.worldData.areaTriggerScriptNames, areaTriggerScripts);
    }

    /// The script of scripted event `id` (`scripted_event_id`); no handle if none serves it. One per event.
    ScriptHandle eventScript(uint id)
    {
        return statelessScript(ScriptKind.event, id, env.worldData.eventScriptNames, eventScripts);
    }

    /// The script of item `entry` (`item_template.ScriptName`); no handle if none serves it.
    ScriptHandle itemScript(uint entry)
    {
        return statelessScript(ScriptKind.item, entry, env.worldData.itemScriptNames, itemScripts);
    }

    private ScriptHandle[uint] spellScripts, areaTriggerScripts, eventScripts, itemScripts; // made on first use (none: no script)

    private ScriptHandle statelessScript(ScriptKind kind, uint id, const string[uint] names, ref ScriptHandle[uint] made)
    {
        if (auto found = id in made)
            return *found;
        const name = id in names;
        return made[id] = name is null ? ScriptHandle.init : scripts.create(kind, *name);
    }
}
