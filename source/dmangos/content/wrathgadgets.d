/// 3.3.5a's gadgets, toys and companions whose spells only name what they do (`Spell.dbc`: a dummy or a script effect):
/// the Scroll of Recall's misfire, the taunt flag, Nitro Boosts' ejector seat, the captured chickens, seats emptied.
module dmangos.content.wrathgadgets;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.dalaran_trespassers : isAlliance;

    /// A Scroll of Recall "becomes unreliable" above its level: the reader is lost, somewhere on its side's world.
    @spell("spell_wrath_scroll_of_recall") @spellIds(48_129, 60_320, 60_321)
    struct ScrollOfRecall
    {
        private enum uint lost = 60_444, allianceSpots = 60_323, hordeSpots = 60_328, spots = 8;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            const reliableTo = spell.spellId == 48_129 ? 40 : spell.spellId == 60_320 ? 70 : 80;
            if (spell.levelOf(e.caster) <= reliableTo)
                return;
            spell.consume();
            spell.castSpell(e.caster, lost, e.caster);
            spell.castSpell(e.caster, (isAlliance(spell.raceOf(e.caster)) ? allianceSpots : hordeSpots)
                + spell.random(spots), e.caster);
        }
    }

    /// The taunt flag goes on one enemy player ("%s plants a battle standard in the corpse of ...").
    @spell("spell_wrath_taunt_flag") @spellIds(51_640)
    struct TauntFlag
    {
        private enum uint flag = 51_657, plants = 28_008;

        void on(ref SpellContext spell, const ref TargetChecked e)
        {
            spell.keepAtMost(1);
            if (!e.target.isPlayer)
                spell.exclude();
        }

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.sayBroadcast(e.caster, plants, e.target);
            spell.castSpell(e.caster, flag, e.target);
        }
    }

    /// Nitro Boosts' backfire throws its wearer up; on the way down, mostly, a parachute opens (four times of five:
    /// TrinityCore's estimate).
    @spell("spell_wrath_ejector_seat") @spellIds(54_621)
    struct EjectorSeat
    {
        private enum uint parachute = 54_649;

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            spell.consume();
            const now = spell.location(e.target);
            Location before;
            const known = spell.auraLocation(e.target, spell.spellId, before);
            spell.setAuraLocation(e.target, spell.spellId, now);
            if (!known || now.z >= before.z)
                return;
            if (spell.random(100) < 80)
                spell.castSpell(e.target, parachute, e.target);
            spell.removeAura(e.target, spell.spellId);
        }
    }

    /// Flown the Coop! and the Chicken Party: a chicken without a net on it is caught by hand.
    @spell("spell_wrath_captured_chicken") @spellIds(51_961)
    struct CapturedChicken
    {
        private enum uint net = 51_959, capture = 51_037, chickenParty = 12_702, flownTheCoop = 12_532;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (spell.hasAura(e.target, net) || (spell.questStatus(e.caster, chickenParty) != QuestProgress.incomplete
                    && spell.questStatus(e.caster, flownTheCoop) != QuestProgress.incomplete))
                return;
            spell.castSpell(e.caster, capture, e.caster);
            spell.despawn(e.target);
        }
    }

    /// The Map of the Geyser Fields is read near a sinkhole.
    @spell("spell_wrath_survey_sinkholes") @spellIds(45_853)
    struct SurveySinkholes
    {
        private static immutable uint[3] sinkholes = [25_664, 25_665, 25_666];

        void on(ref SpellContext spell, const ref CastChecked e)
        {
            foreach (entry; sinkholes)
                if (spell.creatureNearby(e.caster, entry, 30))
                    return;
            spell.refuse();
        }
    }

    /// The Toy Train Set has everyone near it play train; the Piccolo of the Flaming Fire has them dance.
    @spell("spell_wrath_toy_music") @spellIds(61_551, 17_512)
    struct ToyMusic
    {
        private enum uint train = 275, dance = 10;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            spell.consume();
            if (e.target.isPlayer)
                spell.playEmote(e.target, spell.spellId == 17_512 ? dance : train);
        }
    }

    /// What its effect's value names is cast: by whoever is low on health, by Lil' K.T. and the Toxic Wasteling at
    /// what they found.
    @spell("spell_wrath_cast_named") @spellIds(60_596, 69_682, 71_848)
    struct CastNamed
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.castSpell(spell.spellId == 60_596 ? e.target : e.caster, cast(uint) e.value, e.target);
        }
    }

    /// The Toxic Wasteling's meal is gone.
    @spell("spell_wrath_wasteling_devours") @spellIds(71_874)
    struct WastelingDevours
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 1)
                return;
            spell.consume();
            if (e.target.isCreature)
                spell.despawn(e.target);
        }
    }

    /// Eject Passenger and its kin empty one seat of the vehicle they hit: the one their value counts from one, the
    /// first (60603), the third (52205).
    @spell("spell_wrath_eject_passenger") @spellIds(60_603, 52_205, 67_393, 62_539, 64_614)
    struct EjectPassenger
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const seat = spell.spellId == 60_603 ? 0 : spell.spellId == 52_205 ? 2 : e.value - 1;
            if (seat < 0 || seat > 7)
                return;
            if (const rider = spell.passengerIn(e.target, cast(ubyte) seat))
                spell.leaveVehicle(rider);
        }
    }
}
