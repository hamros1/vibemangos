/**
 * Packs client files into an MPQ patch, which the 1.12 client reads over its own archives when it is named
 * `patch-N.MPQ` in its `Data` directory (a higher N wins). Our realm rulesets that change what the client shows
 * (docs/forever: Spell.dbc, Talent.dbc) ship their tables this way.
 *
 *     clientpatch OUT.MPQ DIR
 *
 * Every file under `DIR` goes in by its path below it, with `\` between directories (`DIR/DBFilesClient/Spell.dbc`
 * becomes `DBFilesClient\Spell.dbc`). A `.dbc` file is read first, to refuse one that is not whole.
 */
import std.stdio;

int main(string[] args)
{
    import std.algorithm.searching : endsWith;
    import std.array : replace;
    import std.file : dirEntries, read, SpanMode, write;
    import std.path : relativePath;
    import std.uni : toLower;
    import dmangos.dbc : RawDbc;
    import dmangos.mpq.archive : MpqArchive;
    import dmangos.mpq.writer : ArchiveFile, writeArchive;

    if (args.length != 3)
    {
        stderr.writeln("usage: clientpatch OUT.MPQ DIR");
        return 2;
    }
    ArchiveFile[] files;
    foreach (entry; dirEntries(args[2], SpanMode.depth))
        if (entry.isFile)
        {
            const name = relativePath(entry.name, args[2]).replace("/", `\`);
            auto data = cast(const(ubyte)[]) read(entry.name);
            if (name.toLower.endsWith(".dbc"))
                RawDbc.parse(data, name);
            files ~= ArchiveFile(name, data);
        }
    write(args[1], writeArchive(files));

    // Read back, as the client would.
    auto archive = MpqArchive.open(args[1]);
    scope (exit) archive.close();
    foreach (file; files)
        if (archive.read(file.name) != file.data)
        {
            stderr.writeln(file.name, ": not read back the same");
            return 1;
        }
    writefln("%s: %s files", args[1], files.length);
    return 0;
}
