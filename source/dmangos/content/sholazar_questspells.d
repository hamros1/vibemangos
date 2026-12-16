/// Sholazar Basin's quests: the rifle and the apple, the mammoth harnessed, the hydra's sputum, the fruit shaken down,
/// the Lifewarden's horn and ward, the lifeblood taken, and the spirits of the rivers.
module dmangos.content.sholazar_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// Kick, What Kick?: the RJR rifle at the apple on Lucky Wilhelm's head. Half of the shots miss, one in three hits
    /// the apple, and the rest bring down a tickbird (TrinityCore's odds).
    @spell("spell_wrath_shoot_rjr") @spellIds(51_330)
    struct ShootRjr
    {
        private enum uint wilhelm = 28_054, apple = 28_053, drostan = 28_328, tickbird = 28_093;
        private enum uint miss = 51_332, hit = 51_331, hitBird = 51_366, appleFalls = 51_371, birdFalls = 51_369;
        private enum uint missBelow = 50, hitBelow = 83, goodShot = 27_778;
        private enum float range = 30;
        private static immutable uint[3] wilhelmHurt = [27_755, 27_756, 27_757];
        private static immutable uint[4] drostanMocks = [27_765, 27_764, 27_762, 27_761];

        void on(ref SpellContext spell, const ref CastChecked e)
        {
            if (e.target.entry != wilhelm)
                spell.refuse(CastRefusal.badTargets);
        }

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.target.entry != wilhelm)
                return;
            spell.consume();
            const roll = spell.random(100);
            if (roll >= missBelow && roll < hitBelow)
            {
                if (const fruit = spell.creatureNearby(e.target, apple, range))
                {
                    spell.castSpell(e.caster, hit, fruit);
                    spell.castSpell(fruit, appleFalls, fruit);
                }
                spell.sayBroadcast(e.target, goodShot, e.caster);
                spell.killCredit(e.caster, apple);
                return;
            }
            const bird = roll < missBelow ? EntityRef.init : spell.creatureNearby(e.target, tickbird, range);
            if (bird)
            {
                spell.castSpell(e.caster, hitBird, bird);
                spell.castSpell(bird, birdFalls, bird);
            }
            else
                spell.castSpell(e.caster, miss, e.target);
            spell.sayBroadcast(e.target, wilhelmHurt[spell.random(wilhelmHurt.length)], e.caster);
            if (const hunter = spell.creatureNearby(e.target, drostan, range))
                spell.sayBroadcast(hunter, drostanMocks[spell.random(drostanMocks.length)], e.target);
        }
    }

    /// A Mammoth Undertaking: the harnessed mammoth takes its rider.
    @spell("spell_wrath_mount_mammoth") @spellIds(51_656)
    struct MountMammoth
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint rideMammoth = 51_658;

            if (!e.target.isPlayer)
                return;
            spell.consume();
            spell.castSpell(e.target, rideMammoth, e.caster);
        }
    }

    /// Handed over to Zootfizzle, it goes.
    @spell("spell_wrath_hand_over_mammoth") @spellIds(51_660)
    struct HandOverMammoth
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint rideMammoth = 51_658;

            if (e.effect != 1 || !e.caster.isCreature)
                return;
            spell.consume();
            if (const rider = spell.passengerIn(e.caster, 0))
                spell.removeAura(rider, rideMammoth);
            spell.despawn(e.caster, 500);
        }
    }

    /// The Bittertide hydra's sputum: only one it has spat on can give a sample.
    @spell("spell_wrath_take_sputum_sample") @spellIds(52_308)
    struct TakeSputumSample
    {
        private enum uint hydraSputum = 52_307;

        void on(ref SpellContext spell, const ref CastChecked e)
        {
            if (!spell.hasAura(e.caster, hydraSputum))
                spell.refuse(CastRefusal.reagents);
        }

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (e.effect == 0 && e.value > 0)
                spell.castSpell(e.caster, e.value, e.caster);
        }
    }

    /// Thalgran Blightbringer's deathbolt comes back sevenfold off Freya's Ward.
    @spell("spell_wrath_thalgran_deathbolt") @spellIds(51_854)
    struct ThalgranDeathbolt
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint freyasWard = 51_845, deathbolt = 51_855, retribution = 51_856;

            spell.consume();
            if (spell.hasAura(e.target, freyasWard))
                spell.castSpell(e.target, retribution, e.caster);
            else
                spell.castSpell(e.caster, deathbolt, e.target);
        }
    }

    /// Some Make Lemonade, Some Make Liquor: the tree lets go of a fruit, and now and then of a dwarf.
    @spell("spell_wrath_sturdy_vine_falls") @spellIds(51_840)
    struct SturdyVineFalls
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint dwarfPercent = 5, dwarf = 52_078;
            static immutable uint[4] fruits = [51_836, 51_836, 51_837, 51_839]; // bananas twice as often

            if (!e.target)
                return;
            spell.consume();
            spell.castSpell(e.target, spell.random(100) < dwarfPercent ? dwarf : fruits[spell.random(fruits.length)],
                e.caster);
        }
    }

    /// The Lifewarden's horn blown atop the Glimmering Pillar wakes Freya's Presence; her imported scene does the rest.
    @spell("spell_wrath_call_of_the_lifewarden") @spellIds(51_957)
    struct CallOfTheLifewarden
    {
        void on(ref SpellContext spell, const ref SpellCast e)
        {
            enum uint presence = 28_563, hums = 28_536;
            enum int awakening = 5_000_121;
            EntityRef[1] freya;

            if (!spell.creaturesNearby(e.caster, presence, 50, freya[]))
                return;
            spell.whisper(freya[0], hums, e.caster);
            spell.relay(freya[0], awakening, e.caster);
        }
    }

    /// ditto: the Servants of Freya rise out of the ground.
    @spell("spell_wrath_freyas_servants_rise") @spellIds(51_318)
    struct FreyasServantsRise
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint wakes = 51_335, emerges = 48_195, wildGrowth = 52_948;

            if (!e.target.isCreature)
                return;
            spell.consume();
            spell.unitFlags(e.target, UnitFlag.uninteractible | UnitFlag.immuneToNpc, set: false);
            spell.castSpell(e.target, wakes, e.target);
            spell.castSpell(e.target, wildGrowth, e.target);
            spell.castSpell(e.target, emerges, e.target, triggered: false);
        }
    }

    /// The flying machine to Sholazar warns of the missiles.
    @spell("spell_wrath_flight_to_sholazar_warning") @spellIds(51_071)
    struct FlightToSholazarWarning
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (!e.caster.isCreature || e.value <= 0)
                return;
            spell.consume();
            spell.sayBroadcast(e.caster, e.value);
        }
    }

    /// Salvaging Life's Strength: the lifeblood of an elemental that still glows red.
    @spell("spell_wrath_lifeblood_siphoned") @spellIds(54_190)
    struct LifebloodSiphoned
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint lifebloodCredit = 29_303;

            if (!e.target || e.value <= 0)
                return;
            spell.consume();
            if (!spell.hasAura(e.target, e.value))
                return;
            spell.removeAura(e.target, e.value);
            spell.killCredit(e.caster, lifebloodCredit);
        }
    }

    /// A Cleansing Song: each of Sholazar's waters has its own spirit.
    @spell("spell_wrath_song_of_cleansing") @spellIds(52_941)
    struct SongOfCleansing
    {
        private struct Water { uint area, summonSpirit; }
        private static immutable Water[3] waters = [
            { 4385, 52_954 }, // Bittertide Lake: Atha
            { 4290, 52_958 }, // River's Heart: Ha-Khalan
            { 4388, 52_959 }, // Wintergrasp River: Koosu
        ];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const area = spell.zoneAndAreaOf(e.caster)[1];
            foreach (ref water; waters)
                if (water.area == area)
                    spell.castSpell(e.caster, water.summonSpirit, e.caster);
        }
    }
}
