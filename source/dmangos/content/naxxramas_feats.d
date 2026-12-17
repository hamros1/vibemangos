/// Naxxramas's achievements on 3.3.5a: what their conditions ask, and the credit of the Four Horsemen.
module dmangos.content.naxxramas_feats;

import dmangos.clientversion : isWotlk;
import dmangos.content.naxxramas_shared;
import dmangos.content.raidfeats;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint patchwerkTimer = 10_286, spiderTimer = 9891, horsemenCredit = 59_450;
    private enum uint frostSchool = 4;

    package(dmangos.content) enum NaxxFeat : ubyte { deathAtHeigan, crossedCharges, sporeKilled }

    package struct NaxxFeats
    {
        private FeatMarks marks;
        private ubyte abominations; // killed in Kel'Thuzad's chamber
        private long firstHorseman; // when the first of the Four Horsemen fell
        private bool together;

        void mark(int feat) { marks.mark(feat); }

        void pulled(ref InstanceContext copy, NaxxEncounter which)
        {
            switch (which)
            {
            case NaxxEncounter.heigan: marks.clear(NaxxFeat.deathAtHeigan); break;
            case NaxxEncounter.thaddius: marks.clear(NaxxFeat.crossedCharges); break;
            case NaxxEncounter.loatheb: marks.clear(NaxxFeat.sporeKilled); break;
            case NaxxEncounter.kelthuzad: abominations = 0; break;
            case NaxxEncounter.fourHorsemen:
                firstHorseman = 0;
                together = false;
                break;
            case NaxxEncounter.patchwerk: copy.startTimedAchievements(patchwerkTimer); break;
            default: break;
            }
        }

        void creatureDied(ref InstanceContext copy, EntityRef who, const EncounterState[] encounters)
        {
            bool fighting(NaxxEncounter which) { return encounters[which] == EncounterState.inProgress; }

            if (who.entry == npcSpore && fighting(NaxxEncounter.loatheb))
                marks.mark(NaxxFeat.sporeKilled);
            else if (who.entry == npcUnstoppableAbom && fighting(NaxxEncounter.kelthuzad) && abominations < ubyte.max)
                ++abominations;
            else if (who.entry == npcAnubRekhan)
                copy.startTimedAchievements(spiderTimer);
        }

        /// A horseman fell: "ensuring that they all die within 15 seconds of each other".
        void horsemanDied(ref InstanceContext copy)
        {
            if (!firstHorseman)
                firstHorseman = copy.unixTime;
            together = copy.unixTime - firstHorseman <= 15;
        }

        void horsemenDefeated(ref InstanceContext copy, EntityRef last) { copy.creditSpell(horsemenCredit, last); }

        void judge(ref InstanceContext copy, uint criterion, bool raidFell)
        {
            switch (criterion)
            {
            case 7264, 7548: copy.answer(!marks.marked(NaxxFeat.deathAtHeigan)); break;
            case 7567, 7568: // "without any member of the raid having a frost resist value over 100"
                copy.answer(!anyPlayer(copy, player => copy.resistance(player, frostSchool) > 100));
                break;
            case 7600, 7601: copy.answer(together); break;
            case 7604, 7605: copy.answer(!marks.marked(NaxxFeat.crossedCharges)); break;
            case 7612, 7613: copy.answer(!marks.marked(NaxxFeat.sporeKilled)); break;
            case 7614, 7615: copy.answer(abominations >= 18); break;
            case 7616, 13_233, 13_234, 13_235, 13_236: // The Immortal
            case 7617, 13_237, 13_238, 13_239, 13_240: // The Undying
                copy.answer(!raidFell);
                break;
            default: break;
            }
        }
    }
}
