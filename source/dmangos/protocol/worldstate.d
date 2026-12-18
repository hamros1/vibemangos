/**
 * The 1.12 client's world states, sounds and on-screen messages (docs/PROTOCOL.md): a zone's world states and a change
 * of one, a sound or music played, a notification and an area trigger's message.
 */
module dmangos.protocol.worldstate;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;
import dmangos.clientversion : isTbc;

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
    static if (isTbc)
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

static if (!isTbc) // (1.12's layout; 2.4.3's and 3.3.5a's differ)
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
    // 2.4.3 sends the weather's state, from its type and grade, and no sound (CMaNGOS-tbc and OregonCore
    // `Weather::GetWeatherState`, `SendWeatherUpdateToPlayer`).
    static if (isTbc)
        w.put(weatherState(type, grade));
    else
        w.put(type);
    w.put(grade);
    static if (!isTbc)
        w.put(sound);
    w.put(ubyte(0)); // 0: a smooth change
    return Packet(Opcode.SMSG_WEATHER, w.data);
}

/// 2.4.3's `WeatherState` of weather `type` (fine, rain, snow, storm) at `grade` (CMaNGOS-tbc `GetWeatherState`).
uint weatherState(uint type, float grade) pure nothrow @nogc @safe
{
    enum uint fine = 0, lightRain = 3, mediumRain = 4, heavyRain = 5, lightSnow = 6, mediumSnow = 7, heavySnow = 8,
        lightSandstorm = 22, mediumSandstorm = 41, heavySandstorm = 42;
    if (grade < 0.27f)
        return fine;
    const step = grade < 0.40f ? 0 : grade < 0.70f ? 1 : 2;
    static immutable uint[3][3] states = [[lightRain, mediumRain, heavyRain], [lightSnow, mediumSnow, heavySnow],
        [lightSandstorm, mediumSandstorm, heavySandstorm]];
    switch (type)
    {
    case 1: case 2: case 3: return states[type - 1][step];
    default: return fine;
    }
}

unittest
{
    assert(weatherState(1, 0.2f) == 0 && weatherState(1, 0.3f) == 3 && weatherState(2, 0.5f) == 7);
    assert(weatherState(3, 0.9f) == 42);
}

/// `SMSG_PHASE_SHIFT_CHANGE` (3.3.5a): the player's phases, one bit each. The client keeps the number and shows only
/// the world-state displays of its phases (`CGGameUI::SetPhaseShift`, `WorldStateUI.dbc`'s phase shift).
Packet phaseShiftChange(uint phases)
{
    ByteWriter w;
    w.put(phases);
    return Packet(Opcode.SMSG_PHASE_SHIFT_CHANGE, w.data);
}
