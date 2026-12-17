/**
 * What a creature says at the three moments every boss speaks at (docs/SCRIPTING.md): its pull, a player it kills and
 * its death. A script module declares them beside its scripts, and the server speaks them; a line that belongs to an
 * ability, a phase or a scene is the script's own to say (`CreatureContext.sayText`).
 *
 * ---
 * immutable VoiceRule[] voiceRules = [
 *     VoiceRule(26_861, aggro: [31_464], kill: [31_469, 31_470, 31_471, 31_472], death: [31_473]),
 * ];
 * ---
 */
module dmangos.scripting.voices;

/// The lines of the creatures of entry `creature`: `broadcast_text` ids, or a `script_text` id (negative) where the
/// client has no text. One of several is picked at random.
struct VoiceRule
{
    uint creature;
    immutable(int)[] aggro; /// as a fight begins, unless its script gives the fight up at once
    immutable(int)[] kill;  /// as it kills a player, with a pause between two of them
    immutable(int)[] death; /// as it dies

    /// A line in the old gods' tongue, and the text that gives its meaning: whispered to everyone near as it is said.
    immutable(uint)[2][] meanings;
}
