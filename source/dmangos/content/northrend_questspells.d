/**
 * The small spells between the steps of Borean Tundra's and Howling Fjord's quests: one that only makes somebody
 * cast another, a taxi's delay, the targets a quest item takes. The creatures of these quests are in
 * `boreantundra_amberledge`, `boreantundra_coldarra`, `boreantundra_wilds` and `howlingfjord_questspells`.
 */
module dmangos.content.northrend_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// Who casts the second spell, and at whom.
    private enum Passes : ubyte
    {
        targetAtItself,
        targetAtCaster,
        casterAtItself,
        summonerAtItself, /// the one who called the caster
    }

    /// A dummy or script effect that only makes somebody cast `next` (0: the spell its amount names).
    private struct Passed
    {
        uint spell, next;
        Passes way;
    }

    private immutable Passed[] passed = [
        Passed(45_625, 0, Passes.targetAtCaster),        // Abduction: the captive comes where the sorcerer stood
        Passed(44_455, 0, Passes.targetAtCaster),        // The Way to His Heart: the bull that follows
        Passed(44_462, 0, Passes.summonerAtItself),      // ditto, the bull met its cow: the quest is done
        Passed(43_393, 42_168, Passes.targetAtItself),   // Some Assembly Required: the abomination's control
        Passed(43_365, 43_351, Passes.targetAtItself),   // The Cleansing: the meditation at the shrine
        Passed(50_217, 50_218, Passes.targetAtItself),   // ditto: the turmoil takes the player's looks
        Passed(50_238, 0, Passes.summonerAtItself),      // ditto: its death lets the player fall slowly
    ];

    private enum uint shrineCast = 43_365, cleansingSoul = 43_351, recentMeditation = 61_720, innerTurmoil = 50_167;
    private enum uint cleansingHorde = 11_317, cleansingAlliance = 11_322;

    @spell("spell_wrath_quest_passed_cast")
    @spellIds(45_625, 44_455, 44_462, 43_393, 43_365, 50_217, 50_238)
    struct PassedCast
    {
        /// The shrine's meditation is for those on the quest, once a minute.
        void on(ref SpellContext it, const ref CastChecked e)
        {
            if (it.spellId == shrineCast && (it.hasAura(e.caster, recentMeditation)
                    || (it.questStatus(e.caster, cleansingHorde) != QuestProgress.incomplete
                    && it.questStatus(e.caster, cleansingAlliance) != QuestProgress.incomplete)))
                it.refuse();
        }

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            foreach (const ref p; passed)
                if (p.spell == it.spellId)
                {
                    const next = p.next ? p.next : e.value;
                    const caster = p.way == Passes.casterAtItself ? e.caster
                        : p.way == Passes.summonerAtItself ? it.ownerOf(e.caster) : e.target;
                    if (caster)
                        it.castSpell(caster, next, p.way == Passes.targetAtCaster ? e.caster : caster);
                }
        }
    }

    /// In which state a quest item takes its target.
    private enum Wants : ubyte { alive, wounded, dead }

    /// The creatures a quest item's spell takes (as TrinityCore's conditions have them); any other is refused.
    private struct QuestTarget
    {
        uint spell;
        Wants state;
        uint without; /// not one with this aura
        immutable(uint)[] entries;
    }

    private enum uint arcaneBinder = 45_611, harpoon = 46_607, subdued = 46_675;
    private immutable QuestTarget[] questTargets = [
        QuestTarget(arcaneBinder, Wants.wounded, 0, [25_316]),                       // a Beryl Sorcerer
        QuestTarget(harpoon, Wants.alive, subdued, [26_127]),                        // a Nexus Drake Hatchling
        QuestTarget(44_454, Wants.alive, 0, [24_786, 24_804]),                       // a Reef Bull, following or not
        QuestTarget(45_980, Wants.dead, 0, [25_814]),                                // a Fizzcrank Mechagnome
        QuestTarget(46_485, Wants.dead, 0, [25_814]),
        QuestTarget(46_023, Wants.dead, 0, [25_752, 25_753, 25_758, 25_792, 25_793]), // the robots of the pools
        QuestTarget(46_432, Wants.alive, 0, [25_752, 25_753, 25_758, 25_792]),
    ];

    /// Refuses the cast unless `e.target` is one that the spell's item is for.
    package void checkTarget(ref SpellContext it, const ref CastChecked e)
    {
        import std.algorithm.searching : canFind;

        foreach (const ref q; questTargets)
        {
            if (q.spell != it.spellId)
                continue;
            const health = it.health(e.target);
            const fits = q.state == Wants.dead ? health == 0 : health > 0
                && (q.state != Wants.wounded || health <= it.maxHealth(e.target) / 4);
            if (!e.target.isCreature || !q.entries.canFind(e.target.entry) || !fits
                    || (q.without && it.hasAura(e.target, q.without)))
                it.refuse();
        }
    }

    @spell("spell_wrath_quest_item_target") @spellIds(45_611, 44_454, 46_432)
    struct QuestItemTarget
    {
        void on(ref SpellContext it, const ref CastChecked e) { checkTarget(it, e); }
    }

    /// The flights that start half a second after the one who sends the player off has cast.
    @spell("spell_wrath_quest_taxi_delay") @spellIds(45_992, 46_813, 51_221)
    struct TaxiDelay
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (!e.expired || !e.target.isPlayer)
                return;
            const flight = it.spellId == 45_992 ? 45_883 // Amber Ledge to Beryl Point
                : it.spellId == 46_813 ? 46_814          // Coldarra to the Transitus Shield
                : 44_280;                                // Kamagua to the Explorers' League Outpost
            it.castSpell(e.target, flight, e.target);
        }
    }

    /// Meditating at the Frostblade Shrine: the player's inner turmoil comes out of it.
    @spell("spell_wrath_cleansing_soul") @spellIds(cleansingSoul)
    struct CleansingSoul
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (!e.expired || !e.target.isPlayer)
                return;
            it.castSpell(e.target, innerTurmoil, e.target);
            it.castSpell(e.target, recentMeditation, e.target);
        }
    }

    private enum uint disguise = 43_369, disguiseMark = 68_347;

    /// The worg disguise and the aura that people of the Fjord know it by: neither without the other.
    @spell("spell_wrath_worg_disguise") @spellIds(disguise, disguiseMark)
    struct WorgDisguise
    {
        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (it.spellId == disguise && e.effect == 0)
                it.castSpell(e.target, disguiseMark, e.target);
        }

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            const other = it.spellId == disguise ? disguiseMark : disguise;
            if (e.effect == 0 && it.hasAura(e.target, other))
                it.removeAura(e.target, other);
        }
    }

    private enum uint landMines = 45_750, cannonParts = 43_080, abominationBits = 42_268;

    /// A spell whose only effect is several others at once, cast by its caster.
    @spell("spell_wrath_quest_effects_at_once") @spellIds(landMines, cannonParts, abominationBits)
    struct EffectsAtOnce
    {
        enum uint poison = 42_266, bone = 42_267, bigBone = 42_274;
        static immutable uint[] mines = [45_749, 45_751, 45_752, 45_753, 45_754, 45_755, 45_756, 47_839];
        static immutable uint[] parts = [43_081, 43_082, 43_082];
        static immutable uint[] bits = [poison, bigBone, bone, bigBone, bigBone, poison, bone, poison, poison, bone,
            poison, poison, bigBone, bone, poison, poison, bone, poison, poison, bone, poison];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            it.consume();
            foreach (each; it.spellId == landMines ? mines : it.spellId == cannonParts ? parts : bits)
                it.castSpell(e.caster, each, e.caster);
        }
    }
}
