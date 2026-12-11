/**
 * Packs client files into an MPQ patch, which the 1.12 client reads over its own archives when it is named
 * `patch-N.MPQ` in its `Data` directory (a higher N wins). Our realm rulesets that change what the client shows
 * (docs/forever: Spell.dbc, Talent.dbc) ship their tables this way.
 *
 *     clientpatch OUT.MPQ DIR
 *     clientpatch --extract LIST DIR ARCHIVE...
 *
 * Every file under `DIR` goes in by its path below it, with `\` between directories (`DIR/DBFilesClient/Spell.dbc`
 * becomes `DBFilesClient\Spell.dbc`). A `.dbc` file is read first, to refuse one that is not whole.
 *
 * `--extract` copies the files `LIST` names (a line each, as the client names them, extension included) out of the
 * archives into `DIR`, from the last archive that has each (a later patch over its base, as the client reads them),
 * and names on standard output the ones none has: the textures a newer client's spells show
 * (`tools/forever/patch.py`).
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

    if (args.length >= 5 && args[1] == "--extract")
        return extract(args[2], args[3], args[4 .. $]);
    if (args.length != 3)
    {
        stderr.writeln("usage: clientpatch OUT.MPQ DIR | --extract LIST DIR ARCHIVE...");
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

int extract(string list, string directory, string[] archivePaths)
{
    import std.array : replace;
    import std.file : mkdirRecurse, readText, write;
    import std.path : buildPath, dirName;
    import std.string : lineSplitter, strip;
    import dmangos.mpq.archive : MpqArchive;

    MpqArchive[] archives;
    foreach (path; archivePaths)
        archives ~= MpqArchive.open(path);
    scope (exit)
        foreach (archive; archives)
            archive.close();
    size_t found, missing;
    foreach (line; readText(list).lineSplitter)
    {
        const name = line.strip;
        if (!name.length)
            continue;
        bool done;
        foreach_reverse (archive; archives)
            if (archive.contains(name))
            {
                const path = buildPath(directory, name.replace(`\`, "/"));
                mkdirRecurse(dirName(path));
                write(path, archive.read(name));
                done = true;
                break;
            }
        if (done)
            found++;
        else
        {
            writeln(name);
            missing++;
        }
    }
    stderr.writefln("%s found, %s in none of the archives", found, missing);
    return 0;
}
