/// 3.3.5a's potions, feasts, gadgets and toys whose use does what only a script can (beside `itemeffects`, which every
/// version shares). Spells alike share a table; each id is one of 3.3.5a's Spell.dbc, each line a `broadcast_text`.
module dmangos.content.itemeffects_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.content.itemprocs;
import dmangos.scripting;

static if (isWotlk)
{
    /// The Gnomish Army Knife: it fails to revive a third of the time.
    immutable SpellRule[] spellRules = [SpellRule(54_732, effectChances: [67, 100, 100])];

    /// A feast set out: who made it.
    private struct Feast
    {
        uint spell;
        int text;
    }

    private immutable Feast[] feasts = [
        Feast(57_301, 31_843), Feast(57_426, 31_844), Feast(58_465, 31_846), Feast(58_474, 31_845),
        Feast(66_476, 35_153), // Great, Fish, Gigantic, Small, Bountiful
    ];

    @spell("spell_wrath_item_feast") @spellIds(57_301, 57_426, 58_465, 58_474, 66_476)
    struct FeastSetOut
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            it.consume();
            foreach (ref feast; feasts)
                if (feast.spell == it.spellId)
                    it.say(e.caster, feast.text, e.caster);
        }
    }

    /// The Drums of Forgotten Kings, of the Wild, and the Runescroll of Fortitude: their blessing for each of the raid.
    @spell("spell_wrath_item_raid_blessing") @spellIds(69_378, 69_381, 69_377)
    struct RaidBlessing
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            const blessing = it.spellId == 69_378 ? 72_586 : it.spellId == 69_381 ? 72_588 : 72_590;
            if (e.target)
                it.castSpell(e.caster, blessing, e.target);
        }
    }

    /// The Flask of the North: spell power, attack power or strength, by what the class uses.
    @spell("spell_wrath_item_flask_of_the_north") @spellIds(67_019)
    struct FlaskOfTheNorth
    {
        enum uint spellPower = 67_016, attackPower = 67_017, strength = 67_018;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            static immutable uint[2] either = [spellPower, attackPower], plate = [spellPower, strength];
            it.consume();
            uint flask;
            switch (it.classOf(e.caster))
            {
            case warlock, mage, priest: flask = spellPower; break;
            case deathKnight, warrior: flask = strength; break;
            case rogue, hunter: flask = attackPower; break;
            case druid, shaman: flask = either[it.random(2)]; break;
            case paladin: flask = plate[it.random(2)]; break;
            default: return;
            }
            it.castSpell(e.caster, flask, e.caster);
        }
    }

    /// The Decahedral Dwarven Dice roll a hundred; the Worn Troll Dice, twice six.
    @spell("spell_wrath_item_dice") @spellIds(47_770, 47_776)
    struct Dice
    {
        enum uint dwarven = 47_770;
        enum int dwarvenText = 26_147, trollText = 26_152;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (!e.caster.isPlayer)
                return;
            if (it.spellId == dwarven)
            {
                it.say(e.caster, dwarvenText, e.caster);
                it.randomRoll(e.caster, 1, 100);
                return;
            }
            it.say(e.caster, trollText, e.caster);
            foreach (_; 0 .. 2)
                it.randomRoll(e.caster, 1, 6);
        }
    }

    /// The Titanium Seal of Dalaran: tossed, and caught as it comes down (the missile's spell).
    @spell("spell_wrath_item_seal_of_dalaran") @spellIds(60_458)
    struct SealOfDalaran
    {
        enum int flips = 32_638, heads = 32_663, tails = 32_664;

        void on(ref SpellContext it, const ref SpellCast e)
        {
            it.say(e.caster, flips, e.caster);
            it.say(e.caster, it.random(2) ? heads : tails, e.caster);
        }
    }

    /// The Pygmy Oil: one more coat; at five, half the time, a pygmy.
    @spell("spell_wrath_item_pygmy_oil") @spellIds(53_808)
    struct PygmyOil
    {
        enum uint coat = 53_805, pygmified = 53_806;
        enum enough = 5;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (it.auraStacks(e.caster, coat) < enough || it.random(2))
            {
                it.castSpell(e.caster, coat, e.caster);
                return;
            }
            it.removeAura(e.caster, coat);
            it.castSpell(e.caster, pygmified, e.caster);
        }
    }

    /// Pygmified: its transform names no creature (the model: TrinityCore's).
    @spell("spell_wrath_item_pygmified") @spellIds(PygmyOil.pygmified)
    struct Pygmified
    {
        enum uint pygmy = 22_512;

        void on(ref SpellContext it, const ref AuraApplied e) { it.transformModel(e.target, pygmy); }
    }

    /// The Red Rider Air Rifle: mostly the target is hit; one shot in five, its user.
    @spell("spell_wrath_item_air_rifle") @spellIds(67_533)
    struct AirRifle
    {
        enum uint holding = 65_582, shot = 67_532, ownFoot = 65_577;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.castSpell(e.caster, holding, e.caster);
            if (e.target && it.random(5))
                it.castSpell(e.caster, shot, e.target);
            else
                it.castSpell(e.caster, ownFoot, e.caster);
        }
    }

    /// The Book of Glyph Mastery: a glyph's recipe found, if one is left to find.
    @spell("spell_wrath_item_glyph_mastery") @spellIds(64_323)
    struct GlyphMastery
    {
        void on(ref SpellContext it, const ref CastChecked e)
        {
            if (!it.canDiscover(e.caster))
                it.refuse();
        }

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.discover(e.caster);
        }
    }

    /// The drums of The Burning Crusade: "Cannot affect targets level 80 or higher."
    @spell("spell_wrath_item_old_drums") @spellIds(35_475, 35_476, 35_478)
    struct OldDrums
    {
        enum uint tooHigh = 80;

        void on(ref SpellContext it, const ref TargetChecked e)
        {
            if (it.levelOf(e.target) >= tooHigh)
                it.exclude();
        }
    }
}
