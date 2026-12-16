/// 3.3.5a's potions, feasts, gadgets and toys whose use does what only a script can (beside `itemeffects`, which every
/// version shares). Spells alike share a table; each id is one of 3.3.5a's Spell.dbc, each line a `broadcast_text`.
module dmangos.content.itemeffects_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// `ChrClasses.dbc`
    private enum : ubyte
    {
        warrior = 1, paladin = 2, hunter = 3, rogue = 4, priest = 5, deathKnight = 6, shaman = 7, mage = 8,
        warlock = 9, druid = 11
    }

    /// An item's dummy that casts others: one of them, or each.
    private struct Outcomes
    {
        uint spell;
        uint[] casts;
        bool all;
    }

    private immutable Outcomes[] outcomes = [
        Outcomes(46_203, [46_736, 46_738, 46_739, 46_740]), // the Goblin Weather Machine
        Outcomes(59_640, [59_645, 59_831, 59_843]), // the Underbelly Elixir: a tuskarr, or worse
        Outcomes(64_981, [64_982, 64_983, 64_984]), // the Vanquished Clutches of Yogg-Saron: a tentacle
        Outcomes(23_725, [23_782, 23_783], all: true), // the Lifegiving Gem: the health, and as much healing
        Outcomes(51_582, [30_452]), // Rocket Boots Engaged
        Outcomes(55_004, [54_861]), // Nitro Boosts
    ];

    @spell("spell_wrath_item_outcomes") @spellIds(46_203, 59_640, 64_981, 23_725, 51_582, 55_004)
    struct ItemOutcomes
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            foreach (ref outcome; outcomes)
                if (outcome.spell == it.spellId)
                {
                    if (!outcome.all)
                        it.castSpell(e.caster, outcome.casts[it.random(cast(uint) outcome.casts.length)], e.caster);
                    else
                        foreach (one; outcome.casts)
                            it.castSpell(e.caster, one, e.caster);
                }
        }
    }

    /// A gadget that does `usual`, or fails with `failure` so many times in a hundred.
    private struct Gadget
    {
        uint spell;
        uint usual;
        uint failure;
        uint failurePercent;
        bool failsOnUser;
        bool atSelected; /// its own spell names its user: the opponent is the one selected
    }

    // (How often each fails is TrinityCore's; no data of the client has it.)
    private immutable Gadget[] gadgets = [
        Gadget(30_458, 30_456, 30_457, 14, failsOnUser: true), // the Nigh-Invulnerability Belt
        Gadget(30_507, 30_501, 30_504, 20), // the Poultryizer: a giant, angry chicken
        Gadget(13_280, 13_279, 13_493, 15, failsOnUser: true, atSelected: true), // the Gnomish Death Ray
    ];

    @spell("spell_wrath_item_gadget") @spellIds(30_458, 30_507, 13_280)
    struct UnreliableGadget
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (!e.target)
                return;
            foreach (ref gadget; gadgets)
                if (gadget.spell == it.spellId)
                {
                    const fails = it.random(100) < gadget.failurePercent;
                    const at = gadget.atSelected ? it.victimOf(e.caster) : e.target;
                    it.castSpell(e.caster, fails ? gadget.failure : gadget.usual,
                        fails && gadget.failsOnUser ? e.caster : at);
                }
        }
    }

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

    /// The Crazy Alchemist's and the Mad Alchemist's Potion: "Sometimes has the effect of an additional random potion."
    @spell("spell_wrath_item_alchemists_potion") @spellIds(53_750, 45_051)
    struct AlchemistsPotion
    {
        enum uint crazy = 53_750;
        enum uint nightmareSlumber = 53_753, restoreMana = 43_186, manaRegeneration = 28_509;
        // Healing, Rejuvenation, Indestructible, Speed, Wild Magic, Arcane to Shadow Protection
        static immutable uint[] potions = [43_185, 53_761, 53_762, 53_908, 53_909, 53_910, 53_911, 53_913, 53_914,
            53_915];
        // Outland's elixirs, from Onslaught to Greater Stealth Detection
        static immutable uint[] elixirs = [33_720, 54_452, 33_726, 28_490, 28_491, 28_493, 54_494, 28_501, 28_503,
            38_954, 39_625, 39_626, 39_627, 39_628, 28_502, 28_514, 28_489, 28_496];

        void on(ref SpellContext it, const ref SpellCast e)
        {
            const ofCrazy = it.spellId == crazy;
            uint[24] pool;
            size_t count;
            void add(uint spell) { pool[count++] = spell; }

            foreach (spell; ofCrazy ? potions : elixirs)
                add(spell);
            if (ofCrazy && !it.inCombat(e.caster)) // (it puts to sleep)
                add(nightmareSlumber);
            if (it.maxPower(e.caster, Power.mana) > 0)
                add(ofCrazy ? restoreMana : manaRegeneration);
            it.castSpell(e.caster, pool[it.random(cast(uint) count)], e.caster);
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

    /// Mirren's Drinking Hat: a Loch Modan Lager half the time, a Stouthammer Lite, or an Aerie Peak Pale Ale.
    /// (The spells that made them are the old server's own, in no client: the beers by their items.)
    @spell("spell_wrath_item_mirrens_hat") @spellIds(29_830)
    struct MirrensHat
    {
        static immutable uint[6] beers = [23_584, 23_584, 23_584, 23_585, 23_585, 23_586];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.giveItem(e.caster, beers[it.random(6)]);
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

    /// The Dire Brew: a Dark Iron dwarf's looks, dressed as the class dresses.
    @spell("spell_wrath_item_dire_brew") @spellIds(51_010)
    struct DireBrew
    {
        enum ubyte female = 1;
        static immutable uint[2] cloth = [25_229, 25_233], leather = [25_230, 25_234], mail = [25_231, 25_235],
            plate = [25_232, 25_236];

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            const sex = it.genderOf(e.target) == female ? 1 : 0;
            uint model;
            switch (it.classOf(e.target))
            {
            case priest, mage, warlock: model = cloth[sex]; break;
            case rogue, druid: model = leather[sex]; break;
            case hunter, shaman: model = mail[sex]; break;
            case warrior, paladin, deathKnight: model = plate[sex]; break;
            default: return;
            }
            it.transformModel(e.target, model);
        }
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

    /// Thrallmar's and Honor Hold's Favor: the buff that raises the reputation and experience, as long as they last.
    @spell("spell_wrath_item_hellfire_favor") @spellIds(32_096, 32_098)
    struct HellfireFavor
    {
        enum uint buff = 32_172;

        void on(ref SpellContext it, const ref AuraApplied e) { it.castSpell(e.target, buff, e.target); }
        void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, buff); }
    }

    /// Extract Gas, the Zapthrottle Mote Extractor's: three seconds on, the cloud's motes are the engineer's.
    @spell("spell_wrath_item_extract_gas") @spellIds(30_427)
    struct ExtractGas
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.expired && e.caster.isPlayer && it.harvest(e.caster, e.target) == ActionResult.ok)
                it.despawn(e.target);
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
}
