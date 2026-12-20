/// The durable death generations shared by workers that simulate a hunter and its marked targets.
module dmangos.world.core.huntermarklifetimes;

import core.time : MonoTime, seconds;
import dmangos.mysql : DatabaseException;
import dmangos.world.core.worldenvironment : WorldEnvironment;

package(dmangos.world):

final class HunterMarkLifetimes
{
    private WorldEnvironment env;
    private struct Sample
    {
        uint life;
        MonoTime until;
        bool known;
    }
    private Sample[uint] samples;
    private bool[uint] pending;
    private MonoTime pruneAt;

    this(WorldEnvironment env) { this.env = env; }

    /// Regular checks of active marks share the worker's most recent sample; an incoming mark verifies its generation.
    bool readLife(uint caster, out uint life, bool refresh = false)
    {
        const now = env.now();
        if (now >= pruneAt)
        {
            pruneAt = now + 60.seconds;
            foreach (key; samples.keys)
                if (samples[key].until + 60.seconds <= now)
                    samples.remove(key);
        }
        if (!refresh)
            if (const sample = caster in samples)
                if (sample.until > now)
                {
                    life = sample.life;
                    return sample.known;
                }
        if (caster in pending)
        {
            if (!env.settleWrites())
            {
                samples[caster] = Sample(0, now + 1.seconds, known: false);
                return false;
            }
            pending.remove(caster);
        }
        try
        {
            life = env.worldDatabase.loadHunterMarkLife(caster);
            samples[caster] = Sample(life, now + 1.seconds, known: true);
            return true;
        }
        catch (DatabaseException)
        {
            samples[caster] = Sample(0, now + 1.seconds, known: false);
            return false;
        }
    }

    /// Publish this death before stamping an aura from the hunter's next life.
    void casterDied(uint caster)
    {
        samples.remove(caster);
        env.worldDatabase.advanceHunterMarkLife(caster);
        if (!env.settleWrites())
            pending[caster] = true;
        else
            pending.remove(caster);
    }
}
