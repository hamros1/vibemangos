/**
 * What the people of a dungeon say to each other in a scene its own script plays (`docs/SCRIPTING.md`): a table of
 * lines at times from its start, for speakers the script knows by their entry. A creature's own scene is a
 * `Sequence`; this is for an `InstanceContext`, whose speakers come and go.
 *
 * ---
 * Speech speech;
 * ... steps.after(Step.speak, speech.begin(welcome, horde ? 2 : 1));
 * case Step.speak:
 *     if (const pause = speech.speak(copy, company)) // the creatures seen loaded
 *         steps.after(Step.speak, pause.msecs);
 * ---
 */
module dmangos.scripting.speech;

import core.time : Duration, msecs;
import dmangos.scripting.api : EntityRef, InstanceContext;

/// One line of a scene.
struct SpokenLine
{
    uint at;      /// milliseconds from the scene's start
    uint speaker; /// a creature's entry
    uint text;    /// a `broadcast_text` row
    ubyte side;   /// said only before players of one side: 1 the Alliance, 2 the Horde (0: both)
}

/// A scene under way: the lines still to come.
struct Speech
{
    private immutable(SpokenLine)[] lines;
    private ubyte side;

    /// Begins `scene` before players of `side` (`SpokenLine.side`): how long until its first line.
    Duration begin(immutable(SpokenLine)[] scene, ubyte side = 0)
    {
        lines = scene;
        this.side = side;
        return lines.length ? lines[0].at.msecs : Duration.zero;
    }

    /// Whether there are lines still to come.
    bool busy() const { return lines.length != 0; }

    /// Says what is due, each line by its speaker among `company` (one who is not there is passed over): the
    /// milliseconds until the next; 0 when all is said.
    uint speak(ref InstanceContext copy, const(EntityRef)[] company)
    {
        if (!lines.length)
            return 0;
        const now = lines[0].at;
        while (lines.length && lines[0].at == now)
        {
            const line = lines[0];
            lines = lines[1 .. $];
            if (!line.side || line.side == side)
                foreach (one; company)
                    if (one.entry == line.speaker)
                        copy.sayText(one, line.text);
        }
        return lines.length ? lines[0].at - now : 0;
    }
}
