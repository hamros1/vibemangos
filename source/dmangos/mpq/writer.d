/**
 * Writing MPQ archives (format version 0, as the 1.x client reads them): our own client patches (a `patch-N.MPQ`
 * whose files the client takes over its own), and the archives the reader's tests build.
 *
 * Files are stored by sectors, each compressed with zlib where that saves room (the client's own archives do the
 * same); they are not encrypted. A `(listfile)` names them, as the client's archives do.
 */
module dmangos.mpq.writer;

import dmangos.mpq.crypt;

/// A file to put into an archive: its name as the client asks for it (`DBFilesClient\Spell.dbc`) and its bytes.
struct ArchiveFile
{
    string name;
    const(ubyte)[] data;
}

/// A block of an archive being written: where its stored bytes start (from the header), their size, the file's,
/// and its `MpqFile` flags.
struct WrittenBlock
{
    uint offset;
    uint packedSize;
    uint unpackedSize;
    uint flags;
}

private enum uint headerMagic = 0x1A51504D, headerSize = 32, hashEntryEmpty = 0xFFFFFFFF;
private enum uint fileExists = 0x80000000, fileCompress = 0x00000200;
private enum ubyte zlibCompression = 0x02;

/// `files` (and a `(listfile)` of their names) as an MPQ archive, by sectors of `512 << sectorShift` bytes.
ubyte[] writeArchive(const(ArchiveFile)[] files, ushort sectorShift = 3)
{
    import std.algorithm.comparison : min;
    import std.array : join;
    import std.zlib : compress;

    string[] names;
    foreach (file; files)
        names ~= file.name;
    const listfile = ArchiveFile("(listfile)", cast(const(ubyte)[]) (names.join("\r\n") ~ "\r\n"));
    const sectorSize = 512u << sectorShift;
    ubyte[] body;
    WrittenBlock[] blocks;
    foreach (file; files ~ listfile)
    {
        // The sector offset table (from the file's start), then the sectors: compressed where it saves room.
        const count = (file.data.length + sectorSize - 1) / sectorSize;
        ubyte[][] sectors;
        foreach (i; 0 .. count)
        {
            auto plain = file.data[i * sectorSize .. min((i + 1) * sectorSize, file.data.length)].dup;
            auto packed = cast(ubyte[]) compress(plain);
            sectors ~= packed.length + 1 < plain.length ? [zlibCompression] ~ packed : plain;
        }
        ubyte[] stored;
        uint position = cast(uint) ((count + 1) * 4);
        put32(stored, position);
        foreach (sector; sectors)
        {
            position += cast(uint) sector.length;
            put32(stored, position);
        }
        foreach (sector; sectors)
            stored ~= sector;
        blocks ~= WrittenBlock(cast(uint) (headerSize + body.length), cast(uint) stored.length,
            cast(uint) file.data.length, fileExists | fileCompress);
        body ~= stored;
    }
    return assembleArchive(body, blocks, names ~ listfile.name, sectorShift);
}

/**
 * The archive around `body` (the files' stored bytes, as they follow the 32-byte header): the header, `body`, the
 * encrypted hash table of `names` (name `i` is block `i`) and the encrypted block table of `blocks`.
 */
ubyte[] assembleArchive(const(ubyte)[] body, const(WrittenBlock)[] blocks, const(string)[] names, ushort sectorShift)
in (names.length == blocks.length)
{
    uint hashCount = 16;
    while (hashCount < names.length * 2)
        hashCount *= 2;
    auto hashes = new uint[4][hashCount];
    foreach (ref entry; hashes)
        entry = [hashEntryEmpty, hashEntryEmpty, 0xFFFF_FFFF, hashEntryEmpty];
    foreach (i, name; names)
    {
        auto index = hashString(name, HashType.tableOffset) % hashCount;
        while (hashes[index][3] != hashEntryEmpty)
            index = (index + 1) % hashCount;
        // Name checks, locale 0 (neutral) and platform 0, the block.
        hashes[index] = [hashString(name, HashType.nameA), hashString(name, HashType.nameB), 0, cast(uint) i];
    }
    ubyte[] hashBytes, blockBytes;
    foreach (entry; hashes)
        foreach (word; entry)
            put32(hashBytes, word);
    foreach (block; blocks)
        foreach (word; [block.offset, block.packedSize, block.unpackedSize, block.flags])
            put32(blockBytes, word);
    encryptBlock(hashBytes, hashString("(hash table)", HashType.fileKey));
    encryptBlock(blockBytes, hashString("(block table)", HashType.fileKey));

    ubyte[] header;
    const hashPos = cast(uint) (headerSize + body.length);
    const blockPos = cast(uint) (hashPos + hashBytes.length);
    foreach (word; [headerMagic, headerSize, cast(uint) (blockPos + blockBytes.length)])
        put32(header, word);
    header ~= [ubyte(0), 0, cast(ubyte) sectorShift, cast(ubyte) (sectorShift >> 8)]; // format 0, the sector shift
    foreach (word; [hashPos, blockPos, hashCount, cast(uint) blocks.length])
        put32(header, word);
    return header ~ body ~ hashBytes ~ blockBytes;
}

private void put32(ref ubyte[] buffer, uint value) pure nothrow @safe
{
    import std.bitmanip : nativeToLittleEndian;

    buffer ~= nativeToLittleEndian(value)[];
}

// Written and read back: a file of several sectors (some compressing, some not), a small one, and the listfile.
unittest
{
    import dmangos.mpq.archive : MpqArchive;

    auto big = new ubyte[10_000];
    foreach (i, ref b; big)
        b = cast(ubyte) (i < 5000 ? i % 7 : (i * 2_654_435_761u) >> 24);
    const small = cast(const(ubyte)[]) "WDBC";
    auto archive = MpqArchive.fromBytes(writeArchive([ArchiveFile(`DBFilesClient\Spell.dbc`, big),
        ArchiveFile(`DBFilesClient\Talent.dbc`, small)]));
    assert(archive.read(`DBFilesClient\Spell.dbc`) == big);
    assert(archive.read("dbfilesclient/talent.dbc") == small, "names as the client asks: any case, either slash");
    assert(archive.listfile() == [`DBFilesClient\Spell.dbc`, `DBFilesClient\Talent.dbc`]);
}
