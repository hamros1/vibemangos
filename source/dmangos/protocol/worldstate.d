/**
 * The 1.12 client's world states, sounds and on-screen messages (docs/PROTOCOL.md): a zone's world states and a change
 * of one, a sound or music played, a notification and an area trigger's message.
 */
module dmangos.protocol.worldstate;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// `SMSG_UPDATE_WORLD_STATE`: world state `state` is `value` now.
Packet updateWorldState(uint state, uint value)
{
    ByteWriter w;
    w.put(state);
    w.put(value);
    return Packet(Opcode.SMSG_UPDATE_WORLD_STATE, w.data);
}

/// `SMSG_INIT_WORLD_STATES`: the world states of `zone` on `map`, as (state, value) pairs (2.4.3 names the area too).
Packet initWorldStates(uint map, uint zone, const(uint[2])[] states, uint area = 0)
{
    ByteWriter w;
    w.put(map);
    w.put(zone);
    static if (imported!"dmangos.clientversion".isTbc)
        w.put(area);
    w.put(cast(ushort) states.length);
    foreach (s; states)
    {
        w.put(s[0]);
        w.put(s[1]);
    }
    return Packet(Opcode.SMSG_INIT_WORLD_STATES, w.data);
}

/// `SMSG_PLAY_SOUND`: sound `sound` (`SoundEntries.dbc`) plays.
Packet playSound(uint sound)
{
    ByteWriter w;
    w.put(sound);
    return Packet(Opcode.SMSG_PLAY_SOUND, w.data);
}

/// `SMSG_PLAY_MUSIC`: music `sound` plays.
Packet playMusic(uint sound)
{
    ByteWriter w;
    w.put(sound);
    return Packet(Opcode.SMSG_PLAY_MUSIC, w.data);
}

/// `SMSG_NOTIFICATION`: `text` in the middle of the screen.
Packet notification(string text)
{
    ByteWriter w;
    w.putCString(text);
    return Packet(Opcode.SMSG_NOTIFICATION, w.data);
}

unittest
{
    assert(updateWorldState(2, 3).body_ == [2, 0, 0, 0, 3, 0, 0, 0]);
    assert(initWorldStates(1, 2, [[3, 4]]).body_ == [1, 0, 0, 0, 2, 0, 0, 0, 1, 0, 3, 0, 0, 0, 4, 0, 0, 0]);
    assert(notification("Hi").body_ == ['H', 'i', 0]);
}

/// `SMSG_WEATHER`: weather `type` (`WeatherType`) at `grade` with `sound`, changing smoothly.
Packet weather(uint type, float grade, uint sound)
{
    ByteWriter w;
    w.put(type);
    w.put(grade);
    w.put(sound);
    w.put(ubyte(0)); // 0: a smooth change
    return Packet(Opcode.SMSG_WEATHER, w.data);
}
