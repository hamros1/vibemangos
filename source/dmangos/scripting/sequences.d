/**
 * Timed sequences (docs/SCRIPTING.md, "Sequences"): an intro, a scene, the end of an escort, as a table of beats
 * at times from its start, which a field `Sequence!beats` plays when the script starts it:
 *
 * ---
 * static immutable Beat[] ending = [
 *     { at: 2000, say: -1000786 },
 *     { at: 6000, say: -1000787 },
 *     { at: 15000, call: "onward" },
 *     { at: 21000, say: -1010030, by: 6019 },   // Hornizz, if he is within 100 yards
 * ];
 * Sequence!ending scene;
 * ... scene.start();
 * ---
 *
 * A beat may say a `script_texts` line (`say`, negative) or a broadcast text (`text`), play an emote, cast a spell
 * on the creature itself, signal its dungeon (`signal`, a tag or a number, with `value`), and call a member
 * function of the script (`call`: `void name(ref CreatureContext me)`), in that order. `by` gives the entry of the
 * creature within 100 yards that speaks and emotes; if there is none, those parts are skipped. Its place (the time
 * in it, the next beat) is saved with the script: a sequence carries on where it was. Its pace is a tunable number,
 * `<script name>.<label>.pace`, a percent (100: as written; 200: twice as fast).
 */
module dmangos.scripting.sequences;

import dmangos.scripting.api : CreatureContext, EntityRef;
import dmangos.scripting.tunables : TunableField;

/// One beat of a sequence.
struct Beat
{
    uint at;       /// milliseconds from the sequence's start
    int say;       /// a `script_texts` line (negative; 0: none)
    uint text;     /// a broadcast text (0: none)
    uint emote;    /// an emote (0: none)
    uint spell;    /// a spell the creature casts on itself, triggered (0: none)
    uint signal;   /// a signal to its dungeon (a `Tag` or a number; 0: none)
    int value;     /// the signal's value
    string call;   /// a member function of the script, `void name(ref CreatureContext me)`
    uint by;       /// the entry of a creature within 100 yards that speaks and emotes (0: the creature itself)
}

/// A script's sequence `beats`, labelled `label` in tunable keys and `.debug script`: plain data.
struct Sequence(alias beats, string label = "sequence")
{
    static assert(is(typeof(beats[0]) : const(Beat)), "Sequence takes a table of Beat");
    static foreach (i; 1 .. beats.length)
        static assert(beats[i].at >= beats[i - 1].at, "a sequence's beats go in time order");
    alias beatTable = beats;   /// (for the registry)
    enum sequenceLabel = label; /// ditto

    private int elapsed;  // ms since its start, at its pace
    private ushort next;  // the next beat
    private bool playing;

    /// Starts it from its first beat (again, if it is playing).
    void start()
    {
        elapsed = 0;
        next = 0;
        playing = true;
    }

    /// Stops it where it is.
    void stop() { playing = false; }

    /// Whether it is playing.
    @property bool busy() const { return playing; }

    /// For `.debug script`.
    string toString() const
    {
        import std.format : format;

        return playing ? format!"beat %s of %s, %.1f s in"(next + 1, beats.length, elapsed / 1000.0) : "stopped";
    }

    /// `ms` pass for script `s`, named `name`.
    void run(S)(ref S s, ref CreatureContext me, int ms, string name)
    {
        if (!playing)
            return;
        import dmangos.scripting.areas : tunedFloat;

        const pace = tunedFloat(name ~ "." ~ label ~ ".pace", 100);
        elapsed += cast(int) (ms * (pace > 0 ? pace / 100 : 1));
        while (playing && next < beats.length && beats[next].at <= elapsed)
        {
            const i = next++;
            play(s, me, i);
        }
        if (next >= beats.length)
            playing = false;
    }

    private void play(S)(ref S s, ref CreatureContext me, size_t i)
    {
        switch (i)
        {
            static foreach (j; 0 .. beats.length)
            {
            case j:
                {
                    enum b = beats[j];
                    EntityRef speaker = me.self;
                    static if (b.by)
                        speaker = me.creatureNearby(b.by, 100);
                    if (speaker)
                    {
                        static if (b.say)
                            b.by ? me.sayOther(speaker, b.say) : me.say(b.say);
                        static if (b.text)
                            me.sayAs(speaker, b.text);
                        static if (b.emote)
                        {
                            static if (b.by)
                                static assert(0, "a beat's emote is the creature's own (no `by`)");
                            else
                                me.emote(b.emote);
                        }
                    }
                    static if (b.spell)
                        me.castSelf(b.spell, true);
                    static if (b.signal)
                        me.signalDungeon(b.signal, b.value);
                    static if (b.call.length)
                        __traits(getMember, s, b.call)(me);
                    return;
                }
            }
        default:
            return;
        }
    }
}

/// The tunable number of sequence `Seq`'s pace, of the script named `name`.
TunableField[] sequenceTunables(Seq)(string name)
{
    return [TunableField(name ~ "." ~ Seq.sequenceLabel ~ ".pace", "float", "100", "", &parsesPace)];
}

private bool parsesPace(string text) @safe
{
    import std.conv : to;

    try
        return text.to!float > 0;
    catch (Exception)
        return false;
}
