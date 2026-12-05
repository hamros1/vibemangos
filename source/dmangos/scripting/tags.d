/**
 * Named tags for the signals and questions scripts send each other (docs/SCRIPTING.md, "Tags"): a name such as
 * `ramparts.call_dragon` instead of a number a module picks. Its id is the name's hash, made when the script is
 * compiled, with the top bit set, so it never meets a creature entry, a database condition's number or a number a
 * script picked before tags; a `Tag` converts to that id, so `signal`, `signalDungeon`, `askDungeon` and
 * `Signal.id` take it as they take a number:
 *
 * ---
 * enum Tag callDragon = tag!"ramparts.call_dragon";
 * me.signalDungeon(callDragon);
 * void on(ref InstanceContext copy, const ref Signal e) { if (e.id == callDragon) ... }
 * ---
 *
 * The script runtime collects the tags its modules declare (as module-level `enum Tag`), refuses two names with
 * one id, and names an id (`tagName`).
 */
module dmangos.scripting.tags;

/// A signal's or a question's name, and its id.
struct Tag
{
    uint id;
    string name;
    alias id this;
}

/// The tag named `name`: lower-case words, digits and `_`, parts joined by `.` (`ramparts.call_dragon`).
template tag(string name)
{
    static assert(validTagName(name), "a tag's name is lower-case words joined by '.': " ~ name);
    enum Tag tag = Tag(tagId(name), name);
}

/// The id of the tag named `name`: its 32-bit FNV-1a hash, with the top bit set.
uint tagId(string name) pure nothrow @nogc @safe
{
    uint h = 2_166_136_261;
    foreach (char c; name)
    {
        h ^= c;
        h *= 16_777_619;
    }
    return h | 0x8000_0000;
}

/// Whether `name` is a tag's name.
bool validTagName(string name) pure nothrow @nogc @safe
{
    if (name.length == 0 || name[0] == '.' || name[$ - 1] == '.')
        return false;
    char last;
    foreach (char c; name)
    {
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '.') || (c == '.' && last == '.'))
            return false;
        last = c;
    }
    return true;
}

private __gshared immutable(Tag)[] known; // the script modules' (`ScriptRuntime.of` gives them)

/// The tags the script modules declare: two names with one id fail.
void declareTags(immutable(Tag)[] tags) @trusted
{
    foreach (i, a; tags)
        foreach (b; tags[0 .. i])
            assert(a.id != b.id || a.name == b.name, "tags " ~ a.name ~ " and " ~ b.name ~ " share an id");
    known = tags;
}

/// The name of the tag of `id`, or the number written out if no module declares one.
string tagName(uint id) @trusted
{
    import std.conv : to;

    foreach (t; known)
        if (t.id == id)
            return t.name;
    return id.to!string;
}

unittest
{
    enum Tag call = tag!"ramparts.call_dragon";
    static assert(call.id & 0x8000_0000 && call.id == tagId("ramparts.call_dragon"));
    static assert(tag!"a.b" != tag!"a.c");
    static assert(!__traits(compiles, tag!"Ramparts.Call"));
    static assert(!validTagName("a..b") && !validTagName(".a") && validTagName("zul_gurub.hakkar.2"));
    uint asNumber = call; // as signals and questions take it
    assert(asNumber == call.id);
    declareTags([call]);
    assert(tagName(call.id) == "ramparts.call_dragon" && tagName(7) == "7");
    switch (asNumber)
    {
    case call: break;
    default: assert(0);
    }
}
