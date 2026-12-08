/**
 * 3.3.5a's threat display: what a creature's threat list holds, for the client's threat meter and the target frame's
 * threat colours, mixed into `dmangos.world.creatures.ai.CreatureAI`. Every combat manager tick (1.2 s) the
 * observers are told what changed since the last: each unit's threat (`SMSG_THREAT_UPDATE`, or
 * `SMSG_HIGHEST_THREAT_UPDATE` when its victim changed), those gone (`SMSG_THREAT_REMOVE`), or the list emptied
 * (`SMSG_THREAT_CLEAR`) (baaronz/decomp `CGUnit_C::UpdateThreat` and the packet handlers beside it). Threat is sent
 * in hundredths (the cores' estimate, TrinityCore 3.3.5 `ThreatManager`). 1.12 and 2.4.3 have no such packets.
 */
module dmangos.world.creatures.threatdisplay;

/// See the module documentation.
mixin template ThreatDisplay()
{
    private float[ulong] threatShown; // what its observers were last told
    private ulong victimShown;

    /// Tells its observers what changed in its threat list (3.3.5a; nothing in the others).
    private void showThreat()
    {
        auto map = me.map;
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            import std.algorithm.sorting : sort;
            import dmangos.protocol.combat : threatClear, threatRemove, threatUpdate;

            if (map is null)
                return;
            if (threat.length == 0)
            {
                if (threatShown.length)
                    map.sendToObservers(me.guid, threatClear(me.guid));
                threatShown = null;
                victimShown = 0;
                return;
            }
            foreach (guid; threatShown.byKey)
                if (guid !in threat)
                    map.sendToObservers(me.guid, threatRemove(me.guid, guid));
            const top = victim in threat ? victim : 0;
            bool changed = top != victimShown || threatShown.length != threat.length;
            foreach (guid, amount; threat)
                if (const was = guid in threatShown)
                    changed |= *was != amount;
                else
                    changed = true;
            if (!changed)
                return;
            auto guids = threat.keys;
            guids.sort!((a, b) => threat[a] > threat[b] || (threat[a] == threat[b] && a < b));
            auto amounts = new uint[guids.length];
            foreach (i, guid; guids)
                amounts[i] = threat[guid] > 0 ? cast(uint)(threat[guid] * 100) : 0;
            map.sendToObservers(me.guid, threatUpdate(me.guid, guids, amounts, top, top != victimShown));
            threatShown = threat.dup;
            victimShown = top;
        }
    }
}
