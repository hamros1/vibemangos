/**
 * The scripting framework (docs/SCRIPTING.md): what a script imports.
 *
 * ---
 * import dmangos.scripting;
 *
 * @creature("npc_example")
 * struct Example
 * {
 *     enum Step : ubyte { shout }
 *     Schedule!Step steps;
 *
 *     void on(ref CreatureContext me, const ref EnteredCombat e)
 *     {
 *         steps.every(Step.shout, 10.seconds);
 *     }
 *
 *     void on(ref CreatureContext me, Step step)
 *     {
 *         me.say(-1000001);
 *     }
 * }
 * ---
 */
module dmangos.scripting;

public import core.time : msecs, seconds;
public import dmangos.scripting.api;
public import dmangos.scripting.escort : Escort;
public import dmangos.scripting.follower : Follower; // Kalimdor scripts
public import dmangos.scripting.pack : Pack;
public import dmangos.scripting.speech : Speech, SpokenLine;
public import dmangos.scripting.voices : VoiceRule;
public import dmangos.scripting.walk : Walk;
public import dmangos.scripting.registry : areaTrigger, creature, gameObject, instance, item, keepsDatabaseAi,
    scriptedEvent, spell, spellIds, tbcSpellIds, world, wrathSpellIds;
public import dmangos.scripting.schedule : Schedule;
public import dmangos.scripting.abilities : Abilities, Ability, Aim, enemiesBeyond, enemiesWithin, check, healthAbove,
    healthBelow, heroicOnly, noMeleeAttackers, normalOnly, span, targetLacks, UnitTest, When, Who;
public import dmangos.scripting.phases : Entered, inPhases, Left, Move, Phases;
public import dmangos.scripting.tags : Tag, tag, tagName;
public import dmangos.scripting.areas : Area, areaAt, around, Arrived, Departed, Watched;
public import dmangos.scripting.sequences : Beat, Sequence;
public import dmangos.scripting.state : clock, transient;
public import dmangos.scripting.tunables : source, tunables, tuned;
