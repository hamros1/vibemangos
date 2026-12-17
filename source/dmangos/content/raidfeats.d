/// What the raid achievements of 3.3.5a ask of a fight beyond the boss's death ("without anyone being hit by ..."):
/// the scripts mark what happened, and the copy's script answers the achievement's condition from the marks.
module dmangos.content.raidfeats;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// Something an achievement of the copy turns on happened (`value`: the raid's own number for it).
    package(dmangos.content) enum Tag featMark = tag!"raid.feat_mark";

    /// The marks of the fights under way. A new pull clears its boss's.
    package(dmangos.content) struct FeatMarks
    {
        private ulong bits;

        void mark(uint feat) { bits |= 1UL << feat; }
        bool marked(uint feat) const { return (bits >> feat) & 1; }

        void clear(const(ubyte)[] feats...)
        {
            foreach (feat; feats)
                bits &= ~(1UL << feat);
        }
    }

    /// A 3.3.5a raid's players here (at most the forty the old raids took).
    package(dmangos.content) bool anyPlayer(ref InstanceContext copy, scope bool delegate(EntityRef) has)
    {
        EntityRef[40] raid;
        foreach (player; raid[0 .. copy.players(raid[])])
            if (has(player))
                return true;
        return false;
    }
}
