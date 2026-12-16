/**
 * The Midsummer Fire Festival's torches (3.3.5a): tossing them at braziers (11731, 11922; more, 11921, 11926), juggling
 * them (11657, 11923; more, 11924, 11925), and the cities' flames that cleanse.
 *
 * From the client's Spell.dbc: each spell below, what its success completes, the training's time (40 and 90 seconds).
 * The quests' texts: 8 braziers hit, 20 for more; 4 torches caught in a row, 10 for more. From TrinityCore 3.3.5: who
 * gives the training, the distances a torch is flung, and which throw is which spell.
 */
module dmangos.content.holidays_torches;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint training = 45_716, practice = 46_630, braziersHit = 45_724, marked = 45_723;

    /// How far `a` is from `b` on the ground.
    private float groundDistance(Location a, Location b) pure nothrow @nogc @safe
    {
        import std.math : sqrt;

        return sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
    }

    /// A spot `distance` yards from `from`, anywhere about it.
    private Location spotAbout(ref SpellContext it, Location from, float distance)
    {
        import std.math : cos, PI, sin;

        const angle = it.random(360) * PI / 180;
        return Location(from.x + distance * cos(angle), from.y + distance * sin(angle), from.z, 0);
    }

    /// Torch Target Picker: one brazier not marked yet is, for three seconds.
    @spell("spell_wrath_torch_target_picker") @spellIds(45_907)
    struct TorchTargetPicker
    {
        private enum uint mark = 46_901;

        void on(ref SpellContext it, const ref TargetChecked e)
        {
            if (it.hasAura(e.target, marked))
                it.exclude();
            else
                it.keepAtMost(1);
        }

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.castSpell(e.target, mark, e.target);
            it.castSpell(e.target, marked, e.target);
        }
    }

    /// Torch Toss (land): a marked brazier hit counts; enough of them while the training lasts are its success.
    @spell("spell_wrath_torch_toss") @spellIds(46_054)
    struct TorchToss
    {
        private enum uint trainingDone = 8, practiceDone = 20, removeTorches = 46_074, brazier = 25_535;
        private static immutable uint[2] success = [45_719, 46_651]; // the Alliance's quests and the Horde's
        private enum float reach = 2, thrown = 40;

        /// Whether a marked brazier stands where the torch came down.
        private static bool braziersAt(ref SpellContext it, EntityRef thrower, Location at)
        {
            EntityRef[24] about;
            foreach (one; about[0 .. it.creaturesNearby(thrower, brazier, thrown, about[])])
                if (it.hasAura(one, marked) && groundDistance(it.location(one), at) <= reach)
                    return true;
            return false;
        }

        void on(ref SpellContext it, const ref EffectHit e) { it.consume(); }

        void on(ref SpellContext it, const ref DestinationChosen e)
        {
            if (!e.caster.isPlayer || !braziersAt(it, e.caster, e.at))
                return;
            const wanted = it.hasAura(e.caster, training) ? trainingDone
                : it.hasAura(e.caster, practice) ? practiceDone : 0;
            if (!wanted)
                return;
            it.castSpell(e.caster, braziersHit, e.caster);
            if (it.auraStacks(e.caster, braziersHit) < wanted)
                return;
            foreach (spell; success)
                it.castSpell(e.caster, spell, e.caster);
            it.castSpell(e.caster, removeTorches, e.caster);
            foreach (spell; [training, practice, braziersHit])
                it.removeAura(e.caster, spell);
        }
    }

    /// Torch Tossing Training, and Practice: the marks are seen while it lasts, and the count begins anew.
    @spell("spell_wrath_torch_tossing") @spellIds(training, practice)
    struct TorchTossingTraining
    {
        private enum uint seeMarks = 45_725;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect != 0)
                return;
            it.removeAura(e.target, braziersHit);
            it.castSpell(e.target, seeMarks, e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            it.removeAura(e.target, seeMarks);
            it.removeAura(e.target, braziersHit);
        }
    }

    private enum uint fling = 45_669, flingShadow = 46_105;

    private void flingTorch(ref SpellContext it, EntityRef who, float distance)
    {
        const to = spotAbout(it, it.location(who), distance);
        it.castAt(who, fling, to);
        it.castAt(who, flingShadow, to);
    }

    /// Fling torch: up it goes, to come down thirty yards away.
    @spell("spell_wrath_fling_torch") @spellIds(46_747)
    struct FlingTorch
    {
        private enum float first = 30;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.caster.isPlayer)
                flingTorch(it, e.caster, first);
        }
    }

    /// Juggle Torch (Catch, Quest): where it comes down. Caught by who flung it, it is flung on; missed, the count is
    /// lost.
    @spell("spell_wrath_catch_flung_torch") @spellIds(45_671)
    struct CatchFlungTorch
    {
        private enum uint caught = 45_693, missed = 45_676, removeTorches = 46_084;
        private enum float reach = 3, next = 15;

        private static struct Juggling
        {
            uint quest;
            uint wanted;
            uint success;
        }

        private static immutable Juggling[4] quests = [
            Juggling(11_657, 4, 46_081), Juggling(11_924, 10, 46_081),
            Juggling(11_923, 4, 46_654), Juggling(11_925, 10, 46_654),
        ];

        void on(ref SpellContext it, const ref DestinationChosen e)
        {
            if (!e.caster.isPlayer)
                return;
            if (groundDistance(it.location(e.caster), e.at) > reach)
            {
                it.castAt(e.caster, missed, e.at);
                it.removeAura(e.caster, caught);
                return;
            }
            foreach (ref juggling; quests)
            {
                if (it.questStatus(e.caster, juggling.quest) != QuestProgress.incomplete)
                    continue;
                it.castSpell(e.caster, caught, e.caster);
                if (it.auraStacks(e.caster, caught) < juggling.wanted)
                    return flingTorch(it, e.caster, next);
                it.castSpell(e.caster, juggling.success, e.caster);
                it.castSpell(e.caster, removeTorches, e.caster);
                it.removeAura(e.caster, caught);
                return;
            }
        }

        void on(ref SpellContext it, const ref EffectHit e) { it.consume(); }
    }

    /// Throw Torch (the Juggling Torch, after the quest): the farther, the faster it flies.
    @spell("spell_wrath_throw_juggling_torch") @spellIds(45_819)
    struct ThrowJugglingTorch
    {
        private static struct Throw
        {
            float within;
            uint torch;
            uint shadow;
        }

        private static immutable Throw[3] throws = [
            Throw(10, 45_792, 46_120), Throw(20, 45_806, 46_118), Throw(float.max, 45_816, 46_117)];
        private enum uint upTorch = 45_638, upShadow = 46_121;
        private enum float straightUp = 1.5;

        void on(ref SpellContext it, const ref DestinationChosen e)
        {
            const away = groundDistance(it.location(e.caster), e.at);
            if (away <= straightUp)
            {
                it.castSpell(e.caster, upTorch, e.caster);
                it.castSpell(e.caster, upShadow, e.caster);
                return;
            }
            foreach (ref way; throws)
                if (away <= way.within)
                {
                    it.castAt(e.caster, way.torch, e.at);
                    it.castAt(e.caster, way.shadow, e.at);
                    return;
                }
        }
    }

    /// Juggle Torch (Catch): the nearest to where it comes down who knows how to juggle has it.
    @spell("spell_wrath_catch_juggling_torch") @spellIds(45_644)
    struct CatchJugglingTorch
    {
        private enum uint alliance = 11_657, horde = 11_923, giveTorch = 45_280;
        private enum float reach = 3, thrown = 45;

        void on(ref SpellContext it, const ref DestinationChosen e)
        {
            EntityRef[40] about;
            EntityRef catcher;
            float nearest = reach;
            foreach (one; about[0 .. it.playersNear(e.caster, thrown, about[])])
            {
                const away = groundDistance(it.location(one), e.at);
                if (away > nearest || (it.questStatus(one, alliance) != QuestProgress.rewarded
                        && it.questStatus(one, horde) != QuestProgress.rewarded))
                    continue;
                nearest = away;
                catcher = one;
            }
            if (catcher)
                it.castSpell(catcher, giveTorch, catcher);
        }
    }

    /// Cleansing Flames: the flame of the city whose bonfire it is ("A Thief's Reward" asks for all of them).
    @spell("spell_wrath_cleansing_flames")
    @spellIds(29_126, 29_135, 29_136, 29_137, 29_138, 29_139, 46_671, 46_672)
    struct CleansingFlames
    {
        // Darnassus, Ironforge, Orgrimmar, Stormwind, Thunder Bluff, the Undercity, the Exodar, Silvermoon
        private static immutable uint[2][8] flames = [[29_126, 29_099], [29_135, 29_102], [29_136, 29_130],
            [29_137, 29_101], [29_138, 29_132], [29_139, 29_133], [46_671, 46_690], [46_672, 46_689]];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            it.consume();
            if (e.target.isPlayer)
                foreach (ref flame; flames)
                    if (flame[0] == it.spellId)
                        it.castSpell(e.target, flame[1], e.target);
        }
    }
}
