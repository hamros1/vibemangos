/// The native cinematic keyframes the world uses to stream objects around the client's camera.
module dmangos.protocol.cinematicpositions;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.protocol.movementinfo : Position;

enum string cinematicPositionsFile = "camera-positions.bin";
private enum uint formatMagic = 0x3150_4143; // CAP1
private enum size_t pointBytes = uint.sizeof + 3 * float.sizeof;

struct CameraKeyframe
{
    uint ms;
    Position position;
}

struct CinematicPositions
{
    CameraKeyframe[][][uint] sequences; /// the cameras in CinematicSequences.dbc order, by sequence id

    const(CameraKeyframe)[] camera(uint sequence, size_t index) const
    {
        const found = sequence in sequences;
        return found is null || index >= found.length ? null : (*found)[index];
    }

    static CinematicPositions parse(const(ubyte)[] bytes)
    {
        import std.exception : enforce;

        auto reader = ByteReader(bytes);
        enforce(reader.read!uint == formatMagic, "unsupported cinematic position file");
        const count = reader.read!uint;
        enforce(count <= reader.remaining / 8, "truncated cinematic sequences");
        CinematicPositions result;
        foreach (_; 0 .. count)
        {
            const id = reader.read!uint, cameraCount = reader.read!uint;
            enforce(id != 0 && id !in result.sequences && cameraCount <= 8, "invalid cinematic sequence");
            auto cameras = new CameraKeyframe[][](cameraCount);
            foreach (ref track; cameras)
            {
                const frames = reader.read!uint;
                enforce(frames <= reader.remaining / pointBytes, "truncated camera track");
                track = new CameraKeyframe[](frames);
                foreach (i, ref frame; track)
                {
                    frame.ms = reader.read!uint;
                    frame.position = Position(reader.read!float, reader.read!float, reader.read!float);
                    enforce(frame.position.isFinite && (!i || frame.ms > track[i - 1].ms), "invalid camera keyframe");
                }
            }
            result.sequences[id] = cameras;
        }
        enforce(reader.empty, "extra bytes in the cinematic position file");
        return result;
    }

    ubyte[] encode() const
    {
        import std.algorithm.sorting : sort;

        ByteWriter writer;
        writer.put(formatMagic);
        writer.put(cast(uint) sequences.length);
        foreach (id; sequences.keys.sort())
        {
            const cameras = sequences[id];
            writer.put(id);
            writer.put(cast(uint) cameras.length);
            foreach (track; cameras)
            {
                writer.put(cast(uint) track.length);
                foreach (frame; track)
                {
                    writer.put(frame.ms);
                    writer.put(frame.position.x);
                    writer.put(frame.position.y);
                    writer.put(frame.position.z);
                }
            }
        }
        return writer.release();
    }
}

/// A point between the adjacent native keyframes, clamped to the ends of the track.
Position cameraPosition(const(CameraKeyframe)[] track, uint elapsed)
in (track.length > 0)
{
    import std.range : assumeSorted;

    auto later = track.assumeSorted!((a, b) => a.ms < b.ms).lowerBound(CameraKeyframe(elapsed));
    const k = later.length;
    if (k == 0)
        return track[0].position;
    if (k == track.length)
        return track[$ - 1].position;
    const before = track[k - 1];
    const after = track[k];
    const float fraction = cast(float) (elapsed - before.ms) / (after.ms - before.ms);
    return Position(before.position.x + (after.position.x - before.position.x) * fraction,
        before.position.y + (after.position.y - before.position.y) * fraction,
        before.position.z + (after.position.z - before.position.z) * fraction);
}

unittest
{
    CinematicPositions data;
    data.sequences[81] = [[CameraKeyframe(0, Position(1, 2, 3)), CameraKeyframe(200, Position(3, 6, 9))]];
    const loaded = CinematicPositions.parse(data.encode());
    const track = loaded.camera(81, 0);
    assert(cameraPosition(track, 100) == Position(2, 4, 6));
    assert(cameraPosition(track, 300) == Position(3, 6, 9));
    assert(loaded.camera(81, 1) is null && loaded.camera(82, 0) is null);
}
