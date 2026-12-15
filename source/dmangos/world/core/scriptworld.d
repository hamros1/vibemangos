/**
 * What the world offers the scripts' side of play: the scripts of a spell, an area trigger, an item or a dungeon;
 * database scripts started; signals and questions to scripted creatures, dungeons and maps; the conditions of the
 * world database. The role a part takes for them instead of the whole world context (docs/ARCHITECTURE.md,
 * "Dependencies"); `WorldContext` implements it.
 */
module dmangos.world.core.scriptworld;

import dmangos.scripting.api : ActionResult, EntityRef;
import dmangos.scripting.registry : ScriptHandle;
import dmangos.world.creatures.dbscripts : DbScriptType, ScriptUnique;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.npcdata : BroadcastText;
import dmangos.world.session.opcodes : ChatType;

/// See the module documentation.
interface ScriptWorld
{
    /// The spell script of spell `id` (by name or by id); none if it has none.
    ScriptHandle spellScript(uint id);
    /// The script of area trigger `id`; none if it has none.
    ScriptHandle areaTriggerScript(uint id);
    /// The script of item `entry`; none if it has none.
    ScriptHandle itemScript(uint entry);
    /// The script of the dungeon copy `id`, or null.
    InstanceScript instanceScript(uint id);
    /// The script of continent `map` here, or null.
    InstanceScript worldScript(uint map);

    /// Starts the database script `id` of `type` on `map` (`source`, `target`); false if there is none.
    bool startScript(DbScriptType type, uint id, Map map, ulong source, ulong target,
        ScriptUnique unique = ScriptUnique.no);
    /// The world event `event` happened: its scripts run.
    void scriptedEvent(uint event, Map map, ulong source, ulong target);

    /// Signal `id` (`value`) from `from` to the scripted creature `to` on `map`.
    ActionResult signalCreature(Map map, EntityRef from, EntityRef to, uint id, int value);
    /// Signal `id` to the script of the dungeon copy `instance`.
    void signalDungeon(uint instance, EntityRef from, uint id, int value);
    /// Signal `id` to the scripts of map `map`.
    void signalWorld(uint map, EntityRef from, uint id, int value);
    /// The answer of the dungeon copy `instance`'s script to question `id`.
    int askDungeon(uint instance, EntityRef from, uint id);
    /// The answer of the script of continent `map` to question `id` (0: none here).
    int askWorld(uint map, EntityRef from, uint id);
    /// The `script_texts` row `entry` (negative), the `broadcast_text` row (positive), or null.
    const(BroadcastText)* scriptText(int entry);
    /// How far a say, yell or emote of `type` is heard.
    float listenRange(ChatType type);

    /// Whether the world database's condition `id` holds for `player`.
    bool conditionMet(uint id, ulong player);
    /// Whether the world script state `id` is `expected` (a condition's).
    bool conditionWorldScript(uint id, uint expected);
    /// Whether the encounter `id` of `where`'s dungeon is done (a condition's).
    bool conditionEncounterCompleted(Map where, uint id);
    /// The world state `id` of `where` (a condition's).
    int conditionMapWorldState(Map where, uint id);
    /// The effects of `spell` that pass over creatures of `entry` (`spell_script_target`'s inverse mask).
    uint scriptTargetExclusions(uint spell, uint entry) const;
}
