/// The 1.12.1 New Year fireworks on the imported Classic world and client data.
module dmangos.world.tests.realscripts_newyear;

version (unittest):

import dmangos.clientversion : byVersion;

static if (byVersion!(1, 0, 0))
unittest
{
    import core.time : seconds;
    import std.datetime : DateTime, LocalTime, SysTime;
    import std.typecons : Yes;
    import dmangos.content.worldobjects : NewYearCheerSpeaker;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene;

    if (!haveRealData())
        return;

    enum speaker = 180_749;
    const uint[3] maps = [0, 0, 1];
    const Position[3] places = [Position(-14371, 420.312f, 16.5129f), Position(-8862.08f, 653.898f, 96.1996f),
        Position(-1096.49f, 104.139f, 141.721f)];
    foreach (i; 0 .. maps.length)
    {
        auto s = new Scene(maps[i], places[i]);
        void setClock(DateTime when)
        {
            auto w = &s.w;
            const unixTime = SysTime(when, LocalTime()).toUnixTime;
            w.now += (unixTime - w.context.unixTime).seconds;
            assert(w.context.unixTime == unixTime, "the fixture did not set the calendar clock");
            w.context.calendar.updateGameEvents(w.now, Yes.ignoreThrottle);
        }
        size_t rockets(const(uint)[] entries)
        {
            size_t count;
            foreach (entry; entries)
                count += s.objects(entry).length;
            return count;
        }
        auto large = NewYearCheerSpeaker.large, small = NewYearCheerSpeaker.small;
        setClock(DateTime(2026, 12, 31, 17, 58, 0));
        s.run(3.seconds);
        assert(!s.objects(speaker).length && !rockets(large) && !rockets(small));

        setClock(DateTime(2026, 12, 31, 18, 0, 1));
        assert(s.runUntil(() => rockets(large) + rockets(small) > 0, 5.seconds), "hourly rockets in all three cities");
        assert(s.objects(speaker).length);
        setClock(DateTime(2026, 12, 31, 18, 11, 0));
        s.run(4.seconds);
        assert(!rockets(large) && !rockets(small), "the hourly display stops after ten minutes");

        setClock(DateTime(2027, 1, 1, 0, 10, 28));
        assert(s.runUntil(() => rockets(large) >= 10, 5.seconds), "the midnight encore survives the year boundary");
        assert(!rockets(small), "the midnight encore uses large fireworks");
        setClock(DateTime(2027, 1, 1, 6, 1, 0));
        s.run(4.seconds);
        assert(!s.objects(speaker).length && !rockets(large) && !rockets(small));
    }
}
