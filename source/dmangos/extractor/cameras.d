/// Extracts position tracks for the in-world cinematics from the Client's DBC and M2 files.
module dmangos.extractor.cameras;

import std.exception : enforce;
import std.math : cos, sin;

import dmangos.bytes : ByteReader;
import dmangos.protocol.cinematicpositions : CameraKeyframe, CinematicPositions;
import dmangos.dbc : DbcStore;
import dmangos.mpq.archive : MpqArchive;
import dmangos.protocol.movementinfo : Position;

private struct CameraRow
{
    uint id;
    string model;
    float[4] origin;
}

private struct SequenceRow
{
    uint id;
    uint[8] cameras;
}

CinematicPositions extractCameraPositions(MpqArchive[] archives)
{
    enum camerasFile = "CinematicCamera.dbc";
    enum sequencesFile = "CinematicSequences.dbc";
    const cameras = DbcStore!(CameraRow, "nsxffff").parse(readAsset(archives, "DBFilesClient\\" ~ camerasFile), camerasFile);
    const sequences = DbcStore!(SequenceRow, "nxiiiiiiii").parse(
        readAsset(archives, "DBFilesClient\\" ~ sequencesFile), sequencesFile);
    CameraKeyframe[][uint] tracks;
    CinematicPositions result;
    foreach (ref sequence; sequences.rows)
    {
        CameraKeyframe[][] trackList;
        foreach (id; sequence.cameras)
        {
            if (!id)
                break;
            if (id !in tracks)
            {
                const row = cameras.lookup(id);
                enforce(row !is null && row.model.length >= 4, "cinematic references a missing camera model");
                const name = row.model[0 .. $ - 4] ~ ".m2";
                const model = readAsset(archives, name);
                tracks[id] = model.length ? readPositionTrack(model, row.origin, name) : null;
            }
            trackList ~= tracks[id];
        }
        if (sequence.id && trackList.length)
            result.sequences[sequence.id] = trackList;
    }
    return result;
}

private const(ubyte)[] readAsset(MpqArchive[] archives, string name)
{
    foreach (archive; archives)
        if (archive.contains(name))
            return archive.read(name);
    return null;
}

private struct M2Array
{
    uint length;
    uint offset;

    static M2Array read(ref ByteReader reader)
    {
        return M2Array(reader.read!uint, reader.read!uint);
    }

    ByteReader elements(const(ubyte)[] model, size_t width) const
    {
        enforce(offset <= model.length && length <= (model.length - offset) / width, "truncated camera model array");
        return ByteReader(model[offset .. offset + length * width]);
    }
}

private CameraKeyframe[] readPositionTrack(const(ubyte)[] model, const ref float[4] origin, string name)
{
    import std.string : representation;
    import std.format : format;

    auto header = ByteReader(model);
    enforce(header.readBytes(4) == "MD20".representation, name ~ ": not a camera model");
    const version_ = header.read!uint;
    const wrath = version_ == 264;
    enforce(wrath || version_ == 256 || (version_ >= 260 && version_ <= 263),
        format!"%s: unsupported camera model version %s"(name, version_));
    header.skip((wrath ? 272 : 292) - header.position);
    const cameras = M2Array.read(header);
    if (!cameras.length)
        return null;
    enforce(cameras.offset < model.length, name ~ ": truncated camera model");
    auto camera = ByteReader(model[cameras.offset .. $]);
    camera.skip(16); // type, field of view, and clipping distances
    const interpolation = camera.read!ushort;
    camera.skip(2); // global sequence
    if (!wrath)
        camera.skip(8); // interpolation ranges
    auto times = M2Array.read(camera);
    auto positions = M2Array.read(camera);
    const x = camera.read!float, y = camera.read!float, z = camera.read!float;
    if (wrath && times.length)
    {
        // The cinematic animates on the model's first sequence. Wrath stores one array per model sequence.
        auto timeArrays = times.elements(model, 8);
        auto positionArrays = positions.elements(model, 8);
        times = M2Array.read(timeArrays);
        positions = M2Array.read(positionArrays);
    }
    enforce(times.length == positions.length && interpolation <= 3, name ~ ": invalid position track");
    auto timestamps = times.elements(model, uint.sizeof);
    const coordinates = 3 * float.sizeof;
    const controls = interpolation >= 2 ? 2 * coordinates : 0;
    auto values = positions.elements(model, coordinates + controls);
    const sine = sin(origin[3]), cosine = cos(origin[3]);
    CameraKeyframe[] frames;
    foreach (_; 0 .. times.length)
    {
        const time = timestamps.read!uint;
        const localX = x + values.read!float, localY = y + values.read!float, localZ = z + values.read!float;
        values.skip(controls);
        const point = Position(origin[0] + localX * cosine - localY * sine,
            origin[1] + localX * sine + localY * cosine, origin[2] + localZ);
        enforce(point.isFinite && (!frames.length || time >= frames[$ - 1].ms), name ~ ": invalid keyframe");
        if (frames.length && time == frames[$ - 1].ms)
            frames[$ - 1] = CameraKeyframe(time, point);
        else
            frames ~= CameraKeyframe(time, point);
    }
    return frames;
}
