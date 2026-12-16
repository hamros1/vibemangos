/// Quest spells of Dragonblight, Grizzly Hills, Zul'Drak, Sholazar, the Storm Peaks and Icecrown whose one effect is
/// another spell: what each takes away, and what each makes its caster or its target cast.
module dmangos.content.northrend_questcasts;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// A spell that takes auras off whom its scripted effect reaches.
    private struct Removal { uint spell; uint[2] auras; }

    private immutable Removal[] removals = [
        { 47_393, [47_391] },         // The Focus on the Beach: Ley Line Focus Information
        { 47_615, [47_473] },         // Atop the Woodlands: the same
        { 47_638, [47_636] },         // The End of the Line: the same
        { 48_692, [48_648] },         // The Perfect Dissemblance: its disguise
        { 48_769, [48_761, 48_763] }, // A Fall From Grace: the Raven Priest's images
        { 52_306, [52_307] },         // Sputum Collected: Hydra Sputum
        { 53_010, [52_989] },         // Convocation at Zol'Heb: Akali's Stun
        { 55_048, [54_894] },         // Icefang's ride: its frostbite
        { 57_884, [57_889] },         // Through the Eye: the Eye of the Lich King's view
    ];

    @spell("spell_wrath_quest_ends_auras")
    @spellIds(47_393, 47_615, 47_638, 48_692, 48_769, 52_306, 53_010, 55_048, 57_884)
    struct QuestEndsAuras
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            const who = e.target ? e.target : e.caster;
            foreach (ref row; removals)
                if (row.spell == spell.spellId)
                    foreach (aura; row.auras)
                        if (aura)
                            spell.removeAura(who, aura);
            spell.consume();
        }
    }

    /// The way back from the spirits' side of Drakil'jin ends the sight of it.
    @spell("spell_wrath_leave_other_side") @spellIds(61_613)
    struct LeaveOtherSide
    {
        private enum uint otherSide = 61_611;

        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (e.effect == 0)
                spell.removeAura(e.target, otherSide);
        }
    }

    /// The gems filled in Dragonblight (In Service of Blood, of the Unholy, of Frost): the amount is the spell that
    /// makes the filled gem of the empty one.
    @spell("spell_wrath_quest_casts_amount") @spellIds(47_703, 47_724, 50_252)
    struct QuestCastsAmount
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.value <= 0)
                return;
            spell.consume();
            spell.castSpell(e.caster, e.value, e.caster, triggered: false);
        }
    }

    /// The player behind `who`: itself, the driver of the vehicle it is, or its owner; nobody if it is no player's.
    EntityRef playerBehind(ref SpellContext spell, EntityRef who)
    {
        if (!who || who.isPlayer)
            return who;
        const driver = spell.passengerIn(who, 0);
        const master = driver.isPlayer ? driver : spell.ownerOf(who);
        return master.isPlayer ? master : EntityRef.init;
    }

    /// Kill credits passed on to the player a minion serves: the amount is the credit's spell.
    @spell("spell_wrath_credit_to_master") @spellIds(59_590, 60_039, 60_041)
    struct CreditToMaster
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (!e.target || e.value <= 0)
                return;
            spell.consume();
            if (const master = playerBehind(spell, e.target))
                spell.castSpell(master, e.value, master);
        }
    }

    /// Spells that make their target cast another on itself, as its own cast: reagents are used.
    private struct TargetCast { uint spell, casts; }

    private immutable TargetCast[] targetCasts = [
        { 47_117, 47_118 }, { 47_149, 47_150 }, { 47_316, 47_317 }, // the images of Drakuru
        { 47_405, 47_406 }, { 50_439, 50_440 },                     // ditto
        { 51_864, 51_865 }, { 51_889, 51_865 },                     // Nass, called by Stefan Vadu
        { 53_062, 53_067 },                                         // the True Power of the Tempest, of its two halves
    ];

    @spell("spell_wrath_quest_target_casts")
    @spellIds(47_117, 47_149, 47_316, 47_405, 50_439, 51_864, 51_889, 53_062)
    struct QuestTargetCasts
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (!e.target)
                return;
            spell.consume();
            foreach (ref row; targetCasts)
                if (row.spell == spell.spellId)
                    spell.castSpell(e.target, row.casts, e.target, triggered: false);
        }
    }

    /// Auras that cast, as they come, the spell or the flight they stand for.
    private immutable TargetCast[] auraCasts = [
        { 47_190, 47_189 }, // Toalu'u's Spiritual Incense: the spirit's shape
        { 51_060, 51_226 }, // Lab Work's four ingredients, as each is picked up
        { 51_068, 51_227 },
        { 51_088, 51_228 },
        { 51_094, 51_229 },
        { 53_288, 53_289 }, // Onequah's flight to Light's Breach
        { 53_311, 53_310 }, // the Westfall Brigade's
    ];

    @spell("spell_wrath_quest_aura_casts")
    @spellIds(47_190, 51_060, 51_068, 51_088, 51_094, 53_288, 53_311)
    struct QuestAuraCasts
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            foreach (ref row; auraCasts)
                if (row.spell == spell.spellId)
                    spell.castSpell(e.target, row.casts, e.target);
        }
    }

    /// Several spells in one, cast by the caster on itself.
    private struct Volley { uint spell, casts; ubyte least, most; }

    private immutable Volley[] volleys = [
        { 48_347, 48_351, 1, 1 }, { 48_347, 48_352, 1, 1 }, { 48_347, 48_353, 4, 4 }, // a ballista blown up
        { 48_347, 52_687, 1, 1 },
        { 54_581, 57_444, 1, 1 }, { 54_581, 54_627, 3, 3 }, { 54_581, 54_628, 3, 3 }, // a mammoth's meat
        { 54_581, 54_623, 2, 2 }, { 54_581, 3617, 1, 1 },
        { 55_512, 55_528, 2, 6 },                                                     // Call of Earth
        { 61_122, 61_121, 1, 1 }, { 61_122, 55_038, 1, 1 },                           // Brann, called again
        { 59_576, 52_593, 1, 1 }, { 59_576, 59_579, 1, 1 }, { 59_576, 52_516, 3, 3 }, // an abomination bursts
        { 59_576, 52_520, 1, 1 }, { 59_576, 52_523, 3, 3 },
        { 52_324, 52_325, 1, 1 }, { 52_324, 52_329, 1, 1 }, { 52_324, 52_330, 1, 1 }, // a scourgewagon in pieces
        { 52_324, 52_332, 4, 4 },
    ];

    @spell("spell_wrath_quest_volley") @spellIds(48_347, 52_324, 54_581, 55_512, 59_576, 61_122)
    struct QuestVolley
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            spell.consume();
            foreach (ref row; volleys)
                if (row.spell == spell.spellId)
                    foreach (_; 0 .. row.least + spell.random(row.most - row.least + 1))
                        spell.castSpell(e.caster, row.casts, e.caster);
        }
    }
}
